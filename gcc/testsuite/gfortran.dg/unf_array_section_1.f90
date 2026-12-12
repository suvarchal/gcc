! { dg-do run }
!
! Unformatted I/O of array sections whose elements are not adjacent in
! memory.

program unf_array_section_1
  implicit none
  integer, parameter :: n = 3000
  real(8) :: a(n), ra(n), uv(2,7,300), ruv(2,7,300), c8(n)
  real(4) :: s(n), rs(n)
  integer(1) :: b(n), rb(n)
  complex(8) :: z(n), rz(n)
  logical :: l(n), rl(n)
  character(8) :: conv(2) = ['native  ', 'swap    ']
  character(10) :: acc(2) = ['sequential', 'stream    ']
  integer :: i, j, k, u, ios

  do i = 1, n
    a(i) = i + 0.25d0
    s(i) = i - 0.5
    b(i) = int (mod (i, 100), 1)
    z(i) = cmplx (i, -2*i, 8)
    l(i) = mod (i, 3) == 0
  end do
  uv = reshape ([(real (i, 8), i = 1, size (uv))], shape (uv))

  do k = 1, 2
    do j = 1, 2
      open (newunit=u, form='unformatted', status='scratch', access=acc(j), &
            convert=conv(k)) ! { dg-warning "Extension: CONVERT" }
      write (u) a(1:n:2)
      write (u) a(n:1:-3)
      write (u) uv(1,:,:)
      write (u) uv(2,3:5,2:300:3)
      write (u) s(2::4), b(::5)
      write (u) z(::2)
      write (u) l(::2)
      write (u) a(5:5:2), a(5:4:2), a(1:3:2)
      rewind (u)

      read (u) c8(1:n/2)
      if (any (c8(1:n/2) /= a(1:n:2))) stop 1
      read (u) c8(1:n/3)
      if (any (c8(1:n/3) /= a(n:1:-3))) stop 2

      rewind (u)
      ra = 0; ruv = 0; rs = 0; rb = 0; rz = 0; rl = .false.
      read (u) ra(1:n:2)
      if (any (ra(1:n:2) /= a(1:n:2)) .or. any (ra(2:n:2) /= 0)) stop 3
      read (u) ra(n:1:-3)
      if (any (ra(n:1:-3) /= a(n:1:-3))) stop 4
      read (u) ruv(1,:,:)
      if (any (ruv(1,:,:) /= uv(1,:,:)) .or. any (ruv(2,:,:) /= 0)) stop 5
      read (u) ruv(2,3:5,2:300:3)
      if (any (ruv(2,3:5,2:300:3) /= uv(2,3:5,2:300:3))) stop 6
      read (u) rs(2::4), rb(::5)
      if (any (rs(2::4) /= s(2::4)) .or. any (rb(::5) /= b(::5)) &
          .or. rs(3) /= 0 .or. rb(2) /= 0) stop 7
      read (u) rz(::2)
      if (any (rz(::2) /= z(::2)) .or. any (rz(2::2) /= 0)) stop 8
      read (u) rl(::2)
      if (any (rl(::2) .neqv. l(::2)) .or. any (rl(2::2))) stop 9
      ra = 0
      read (u) ra(5:5:2), ra(5:4:2), ra(1:3:2)
      if (ra(5) /= a(5) .or. ra(1) /= a(1) .or. ra(3) /= a(3) &
          .or. ra(2) /= 0) stop 10
      close (u)
    end do
  end do

  ! A record that is too short is an error, the end of a stream file an
  ! end-of-file condition.
  open (newunit=u, form='unformatted', status='scratch')
  write (u) a(1:100)
  rewind (u)
  read (u, iostat=ios) ra(1:400:2)
  if (ios <= 0) stop 11
  close (u)
  open (newunit=u, form='unformatted', status='scratch', access='stream')
  write (u) a(1:100)
  rewind (u)
  read (u, iostat=ios) ra(1:400:2)
  if (ios >= 0) stop 12
  close (u)
end program
