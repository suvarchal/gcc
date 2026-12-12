! { dg-do run }
! { dg-additional-options "-fdump-tree-original" }
!
! Unformatted I/O of an array of a derived type whose components all have
! one numeric type is done as one array of that type.

program unf_derived_array_1
  implicit none
  type pair
    real(8) :: x, y
  end type
  type nested
    type(pair) :: p
    real(8) :: v(3)
  end type
  type mixed
    real(8) :: x
    integer :: i, j
  end type
  integer, parameter :: n = 50
  type(pair) :: a(n), ra(n), b(4,5), rb(4,5)
  type(nested) :: c(n), rc(n)
  type(mixed) :: m(n), rm(n)
  real(8) :: flat(5*n)
  character(8) :: conv(2) = ['native  ', 'swap    ']
  integer :: i, j, k, u

  do i = 1, n
    a(i) = pair (i, -i)
    c(i) = nested (pair (i, 2*i), [3d0*i, 4d0*i, 5d0*i])
    m(i) = mixed (i, 2*i, 3*i)
  end do
  do j = 1, 5
    do i = 1, 4
      b(i,j) = pair (10*i+j, 0.5d0*i)
    end do
  end do

  do k = 1, 2
    open (newunit=u, form='unformatted', status='scratch', convert=conv(k)) ! { dg-warning "Extension: CONVERT" }
    write (u) a
    write (u) b
    write (u) a(11:20)
    write (u) c
    write (u) m
    write (u) a(1:n:2)
    rewind (u)

    read (u) flat(1:2*n)
    if (any (flat(1:2*n:2) /= a%x) .or. any (flat(2:2*n:2) /= a%y)) stop 1
    backspace (u)
    read (u) ra
    if (any (ra%x /= a%x) .or. any (ra%y /= a%y)) stop 2
    read (u) rb
    if (any (rb%x /= b%x) .or. any (rb%y /= b%y)) stop 3
    ra = pair (0, 0)
    read (u) ra(11:20)
    if (any (ra(11:20)%x /= a(11:20)%x) .or. any (ra(11:20)%y /= a(11:20)%y) &
        .or. ra(10)%x /= 0 .or. ra(21)%x /= 0) stop 4
    read (u) flat
    if (any (flat(1::5) /= c%p%x) .or. any (flat(2::5) /= c%p%y) &
        .or. any (flat(5::5) /= c%v(3))) stop 5
    backspace (u)
    read (u) rc
    if (any (rc%p%y /= c%p%y) .or. any (rc%v(2) /= c%v(2))) stop 6
    read (u) rm
    if (any (rm%x /= m%x) .or. any (rm%i /= m%i) .or. any (rm%j /= m%j)) stop 7
    ra = pair (0, 0)
    read (u) ra(1:n:2)
    if (any (ra(1:n:2)%y /= a(1:n:2)%y) .or. any (ra(2:n:2)%y /= 0)) stop 8
    close (u)
  end do
end program

! a, b, a(11:20) and c, written and read: 8 arrays.  flat is read twice.
! { dg-final { scan-tree-dump-times "_gfortran_transfer_array_write" 4 "original" } }
! { dg-final { scan-tree-dump-times "_gfortran_transfer_array " 6 "original" } }
