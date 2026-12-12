! { dg-do run }
!
! Formatted asynchronous WRITE statements with the same format while
! earlier ones are pending: the parsed format in the unit's format cache
! was shared between them, and the modes of the unit were changed under
! the pending statements.

program async_io_14
  implicit none
  integer, parameter :: n = 20000
  integer, asynchronous :: k(n)
  real(8), asynchronous :: x(n)
  integer :: i, kk
  real(8) :: xx
  character(12) :: line

  k = [(i, i = 1, n)]
  x = 0.5d0 * k
  open (10, file='async_io_14.dat', status='replace', asynchronous='yes')
  do i = 1, n
    write (10, '(i8,f12.2)', asynchronous='yes') k(i), x(i)
  end do
  close (10)
  open (10, file='async_io_14.dat', status='old')
  do i = 1, n
    read (10, '(i8,f12.2)') kk, xx
    if (kk /= k(i) .or. xx /= x(i)) stop 1
  end do
  do i = 1, n
    k(i) = 0
    x(i) = 0
  end do
  close (10)
  open (10, file='async_io_14.dat', status='old', asynchronous='yes')
  do i = 1, n
    read (10, '(i8,f12.2)', asynchronous='yes') k(i), x(i)
  end do
  wait (10)
  do i = 1, n
    if (k(i) /= i .or. x(i) /= 0.5d0 * i) stop 2
  end do
  close (10, status='delete')

  ! A statement with another decimal mode must not change pending ones.
  open (10, file='async_io_14.dat', status='replace', asynchronous='yes')
  do i = 1, 2000
    write (10, '(f12.2)', asynchronous='yes') x(i)
    write (10, '(f12.2)', asynchronous='yes', decimal='comma') x(i)
  end do
  close (10)
  open (10, file='async_io_14.dat', status='old')
  do i = 1, 2000
    read (10, '(a)') line
    if (index (line, '.') == 0 .or. index (line, ',') /= 0) stop 3
    read (10, '(a)') line
    if (index (line, ',') == 0 .or. index (line, '.') /= 0) stop 4
  end do
  close (10, status='delete')
end program async_io_14
