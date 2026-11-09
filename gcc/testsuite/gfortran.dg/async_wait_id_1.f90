! { dg-do run }
! { dg-additional-options "-pthread" }
! WAIT with ID= used to return as soon as the *previous* operation had
! completed (off by one in async_wait_id), so a wait on the first ID of a
! unit was a no-op.  Make the first write slow (formatted conversion of
! many reals on the I/O thread) and check that after WAIT its record is
! on disk, and that INQUIRE(PENDING=, ID=) agrees.
program async_wait_id_1
  implicit none
  integer, parameter :: n = 500000
  real(8), allocatable, asynchronous :: a(:)
  integer :: id1, id2, i
  integer(8) :: sz
  logical :: p1, p2
  allocate (a(n))
  a = [(1.0d0 + i, i = 1, n)]
  open (10, file='async_wait_id_1.dat', asynchronous='yes', status='replace')
  write (10, '(es24.16)', asynchronous='yes', id=id1) a
  write (10, '(es24.16)', asynchronous='yes', id=id2) a(1:10)
  if (id1 == id2) stop 1
  wait (10, id=id1)
  ! Everything of the first statement must have reached the file, except
  ! for what may still sit in the stream buffer.
  inquire (file='async_wait_id_1.dat', size=sz)
  if (sz < int(n, 8) * 24 - 8192) stop 2
  inquire (10, id=id1, pending=p1)
  if (p1) stop 3
  wait (10, id=id2)
  inquire (10, id=id2, pending=p2)
  if (p2) stop 4
  close (10, status='delete')
end program async_wait_id_1
