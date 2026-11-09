! { dg-do run }
! Pointer arrays of intrinsic numeric type are passed to the I/O library by
! descriptor instead of being scalarized.  A pointer into a derived-type
! component has a span larger than the element size; the library must walk
! the array with the span.  Also pointer sections with strides, 2-D, and
! both synchronous and asynchronous transfer.
program pointer_array_io_1
  implicit none
  type :: t
     real(8) :: x
     integer :: tag
     real(8) :: y
  end type t
  type(t), target :: d(100)
  real(8), pointer :: px(:), py(:), ps(:), p2(:,:)
  integer, pointer :: pt(:)
  real(8), allocatable, target :: a(:,:)
  real(8) :: rx(100), ry(100), rs(50), r2(20, 30)
  integer :: rt(100), i, j, id

  do i = 1, 100
     d(i) = t (1.0d0 * i, 1000 + i, -1.0d0 * i)
  end do
  allocate (a(40, 60))
  do j = 1, 60
     do i = 1, 40
        a(i, j) = 100 * j + i
     end do
  end do
  px => d%x
  py => d%y
  pt => d%tag
  ps => d(1:100:2)%x
  p2 => a(1:40:2, 1:60:2)

  open (10, file='pointer_array_io_1.bin', form='unformatted', status='replace')
  write (10) px, py, pt, ps, p2
  close (10)
  open (10, file='pointer_array_io_1.bin', form='unformatted', status='old')
  read (10) rx, ry, rt, rs, r2
  close (10)
  if (any (rx /= d%x)) stop 1
  if (any (ry /= d%y)) stop 2
  if (any (rt /= d%tag)) stop 3
  if (any (rs /= d(1:100:2)%x)) stop 4
  if (any (r2 /= a(1:40:2, 1:60:2))) stop 5

  ! Asynchronous, with the pointer items read back through pointers too.
  open (10, file='pointer_array_io_1.bin', form='unformatted', status='replace', &
        asynchronous='yes')
  write (10, asynchronous='yes', id=id) px, p2
  wait (10, id=id)
  rewind (10)
  d%x = 0
  a = 0
  read (10, asynchronous='yes', id=id) px, p2
  wait (10, id=id)
  close (10, status='delete')
  if (any (d%x /= [(1.0d0 * i, i = 1, 100)])) stop 6
  if (any (d%y /= [(-1.0d0 * i, i = 1, 100)])) stop 7   ! neighbours untouched
  do j = 1, 30
     do i = 1, 20
        if (a(2 * i - 1, 2 * j - 1) /= 100 * (2 * j - 1) + 2 * i - 1) stop 8
     end do
  end do
  if (a(2, 2) /= 0) stop 9                                ! gaps untouched
end program pointer_array_io_1
