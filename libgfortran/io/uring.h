/* Copyright (C) 2026 Free Software Foundation, Inc.

   This file is part of the GNU Fortran runtime library (libgfortran).

   Libgfortran is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 3, or (at your option)
   any later version.

   Libgfortran is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   Under Section 7 of GPL version 3, you are granted additional
   permissions described in the GCC Runtime Library Exception, version
   3.1, as published by the Free Software Foundation.

   You should have received a copy of the GNU General Public License and
   a copy of the GCC Runtime Library Exception along with this program;
   see the files COPYING3 and COPYING.RUNTIME respectively.  If not, see
   <http://www.gnu.org/licenses/>.  */

/* Deferred writes through Linux io_uring, used by unix.c for units
   opened with ASYNCHRONOUS='YES' when GFORTRAN_ASYNC_URING is set.  The
   ring is driven with raw system calls; there is no thread.  */

#ifndef GFOR_URING_H
#define GFOR_URING_H

#if defined (__linux__) && defined (__has_include)
# if __has_include (<linux/io_uring.h>)
#  define HAVE_GFC_URING 1
# endif
#endif

#ifdef HAVE_GFC_URING

#include <linux/io_uring.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <string.h>
#include <errno.h>

#define GFC_URING_ENTRIES 64
#define GFC_URING_MAX_INFLIGHT 256
#define GFC_URING_MAX_WRITE (1 << 30)
#define GFC_URING_SPARE_MIN (1 << 20)
#define GFC_URING_SPARES 256
#define GFC_URING_BUFFER_SIZE (8 << 20)

/* A buffer owned by the ring, shared by the requests cut from it.  */
typedef struct gfc_uring_buf
{
  void *p;
  size_t cap;
  int refs;
}
gfc_uring_buf;

typedef struct gfc_uring_req
{
  gfc_uring_buf *owner;
  const char *buf;
  size_t len;
  gfc_offset off;
  int fd;
}
gfc_uring_req;

typedef struct gfc_uring
{
  int fd;
  unsigned *sq_head, *sq_tail, *sq_mask, *sq_array;
  unsigned *cq_head, *cq_tail, *cq_mask;
  struct io_uring_sqe *sqes;
  struct io_uring_cqe *cqes;
  void *ring_map;
  size_t ring_size, sqes_size;
  unsigned entries;
  unsigned inflight;
  /* Highest file offset touched by a write still in flight.  */
  gfc_offset hi;
  /* First error of a deferred write, reported at the next wait.  */
  int err;
  /* Large buffers kept for the next copies.  */
  struct { void *p; size_t cap; } spare[GFC_URING_SPARES];
  int nspare;
}
gfc_uring;

static inline void
gfc_uring_destroy (gfc_uring *u)
{
  if (u->sqes)
    munmap (u->sqes, u->sqes_size);
  if (u->ring_map)
    munmap (u->ring_map, u->ring_size);
  if (u->fd >= 0)
    close (u->fd);
  for (int i = 0; i < u->nspare; i++)
    free (u->spare[i].p);
  free (u);
}

static inline gfc_uring *
gfc_uring_create (void)
{
  struct io_uring_params p;
  gfc_uring *u = xcalloc (1, sizeof (*u));
  char *r;

  memset (&p, 0, sizeof (p));
  u->fd = syscall (__NR_io_uring_setup, GFC_URING_ENTRIES, &p);
  if (u->fd < 0 || !(p.features & IORING_FEAT_SINGLE_MMAP)
      || !(p.features & IORING_FEAT_NODROP))
    goto fail;

  u->ring_size = p.sq_off.array + p.sq_entries * sizeof (unsigned);
  size_t cq = p.cq_off.cqes + p.cq_entries * sizeof (struct io_uring_cqe);
  if (cq > u->ring_size)
    u->ring_size = cq;
  r = mmap (NULL, u->ring_size, PROT_READ | PROT_WRITE, MAP_SHARED, u->fd,
	    IORING_OFF_SQ_RING);
  if (r == MAP_FAILED)
    goto fail;
  u->ring_map = r;
  u->sqes_size = p.sq_entries * sizeof (struct io_uring_sqe);
  u->sqes = mmap (NULL, u->sqes_size, PROT_READ | PROT_WRITE, MAP_SHARED,
		  u->fd, IORING_OFF_SQES);
  if (u->sqes == MAP_FAILED)
    {
      u->sqes = NULL;
      goto fail;
    }
  u->sq_head = (unsigned *) (r + p.sq_off.head);
  u->sq_tail = (unsigned *) (r + p.sq_off.tail);
  u->sq_mask = (unsigned *) (r + p.sq_off.ring_mask);
  u->sq_array = (unsigned *) (r + p.sq_off.array);
  u->cq_head = (unsigned *) (r + p.cq_off.head);
  u->cq_tail = (unsigned *) (r + p.cq_off.tail);
  u->cq_mask = (unsigned *) (r + p.cq_off.ring_mask);
  u->cqes = (struct io_uring_cqe *) (r + p.cq_off.cqes);
  u->entries = p.sq_entries;
  return u;

 fail:
  gfc_uring_destroy (u);
  return NULL;
}

static inline void
gfc_uring_buf_unref (gfc_uring *u, gfc_uring_buf *b)
{
  if (b == NULL || --b->refs > 0)
    return;
  if (b->cap >= GFC_URING_SPARE_MIN && u->nspare < GFC_URING_SPARES)
    {
      u->spare[u->nspare].p = b->p;
      u->spare[u->nspare].cap = b->cap;
      u->nspare++;
    }
  else
    free (b->p);
  free (b);
}

/* Consume the completions that have arrived.  */
static inline void
gfc_uring_reap (gfc_uring *u)
{
  unsigned head = *u->cq_head;

  while (head != __atomic_load_n (u->cq_tail, __ATOMIC_ACQUIRE))
    {
      struct io_uring_cqe *c = &u->cqes[head & *u->cq_mask];
      gfc_uring_req *q = (gfc_uring_req *) (uintptr_t) c->user_data;
      int res = c->res;

      head++;
      __atomic_store_n (u->cq_head, head, __ATOMIC_RELEASE);

      /* Finish a short write here.  */
      while (res >= 0 && (size_t) res < q->len)
	{
	  q->buf += res;
	  q->off += res;
	  q->len -= res;
	  res = pwrite (q->fd, q->buf, q->len, q->off);
	  if (res < 0 && errno == EINTR)
	    res = 0;
	  else if (res < 0)
	    res = -errno;
	  else if (res == 0)
	    res = -ENOSPC;
	}
      if (res < 0 && u->err == 0)
	u->err = -res;
      gfc_uring_buf_unref (u, q->owner);
      free (q);
      u->inflight--;
    }
  if (u->inflight == 0)
    u->hi = 0;
}

/* Memory for a copy of NBYTES; *CAP receives its capacity.  */
static inline void *
gfc_uring_alloc (gfc_uring *u, size_t nbytes, size_t *cap)
{
  int best = -1;

  gfc_uring_reap (u);
  for (int i = 0; i < u->nspare; i++)
    if (u->spare[i].cap >= nbytes
	&& (best < 0 || u->spare[i].cap < u->spare[best].cap))
      best = i;
  if (best >= 0)
    {
      void *p = u->spare[best].p;
      *cap = u->spare[best].cap;
      u->spare[best] = u->spare[--u->nspare];
      return p;
    }
  *cap = nbytes;
  return xmalloc (nbytes);
}

static inline int
gfc_uring_enter (gfc_uring *u, unsigned submit, unsigned wait)
{
  int r;
  do
    r = syscall (__NR_io_uring_enter, u->fd, submit, wait,
		 wait ? IORING_ENTER_GETEVENTS : 0, NULL, 0);
  while (r < 0 && errno == EINTR);
  return r;
}

/* Wait for every deferred write.  Returns 0, or -1 with errno set to the
   first error since the last call.  */
static inline int
gfc_uring_wait (gfc_uring *u)
{
  gfc_uring_reap (u);
  while (u->inflight > 0)
    {
      if (gfc_uring_enter (u, 0, 1) < 0)
	{
	  if (u->err == 0)
	    u->err = errno;
	  break;
	}
      gfc_uring_reap (u);
    }
  if (u->err)
    {
      errno = u->err;
      u->err = 0;
      return -1;
    }
  return 0;
}

static inline unsigned
gfc_uring_pending (gfc_uring *u)
{
  gfc_uring_reap (u);
  return u->inflight;
}

/* Queue NBYTES at BUF for file offset OFF.  With OWNER the data lives in
   a buffer the ring frees; without, the caller keeps BUF unchanged until
   gfc_uring_wait.  A write that starts below the end of one in flight is
   held back by the kernel until those have completed, so overlapping
   writes take effect in the order they were issued.  */
static inline int
gfc_uring_write (gfc_uring *u, int fd, const void *buf, size_t nbytes,
		 gfc_offset off, void *owned, size_t owned_cap)
{
  gfc_uring_buf *owner = NULL;
  const char *p = buf;

  if (owned)
    {
      owner = xmalloc (sizeof (*owner));
      owner->p = owned;
      owner->cap = owned_cap;
      owner->refs = 1;
    }

  while (nbytes > 0)
    {
      size_t n = nbytes < GFC_URING_MAX_WRITE ? nbytes : GFC_URING_MAX_WRITE;
      gfc_uring_req *q;
      struct io_uring_sqe *s;
      unsigned tail, i;

      gfc_uring_reap (u);
      while (u->inflight >= GFC_URING_MAX_INFLIGHT)
	{
	  if (gfc_uring_enter (u, 0, 1) < 0)
	    goto fail;
	  gfc_uring_reap (u);
	}

      q = xmalloc (sizeof (*q));
      q->owner = owner;
      q->buf = p;
      q->len = n;
      q->off = off;
      q->fd = fd;

      tail = *u->sq_tail;
      i = tail & *u->sq_mask;
      s = &u->sqes[i];
      memset (s, 0, sizeof (*s));
      s->opcode = IORING_OP_WRITE;
      s->fd = fd;
      s->addr = (uintptr_t) p;
      s->len = n;
      s->off = off;
      s->flags = off < u->hi ? IOSQE_IO_DRAIN : 0;
      s->user_data = (uintptr_t) q;
      u->sq_array[i] = i;
      __atomic_store_n (u->sq_tail, tail + 1, __ATOMIC_RELEASE);

      if (gfc_uring_enter (u, 1, 0) != 1)
	{
	  /* Nothing was consumed; take the entry back.  */
	  __atomic_store_n (u->sq_tail, tail, __ATOMIC_RELEASE);
	  free (q);
	  goto fail;
	}
      if (owner)
	owner->refs++;
      u->inflight++;
      if (off + (gfc_offset) n > u->hi)
	u->hi = off + n;
      p += n;
      off += n;
      nbytes -= n;
    }
  gfc_uring_buf_unref (u, owner);
  return 0;

 fail:
  {
    int e = errno;
    gfc_uring_buf_unref (u, owner);
    errno = e;
  }
  return -1;
}

#endif /* HAVE_GFC_URING */
#endif /* GFOR_URING_H */
