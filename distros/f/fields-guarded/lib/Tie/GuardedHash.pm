package Tie::GuardedHash;

use strict;
use warnings;

use Tie::Hash ();

our $VERSION = '1.000002';

=head1 NAME

Tie::GuardedHash - Tied hash that allows access control on the hash operations

=head1 VERSION

version 1.000002

=head1 SYNOPSIS

    use Tie::GuardedHash;

    my $access_validator = sub { die 'CLEAR is not allowed on this hash' if (caller(1))[3] eq 'Tie::GuardedHash::CLEAR' };

    tie(%hash, 'Tie::GuardedHash', $access_validator);
    tie(%hash, 'Tie::GuardedHash', $access_validator, \%base_hash);

=head1 DESCRIPTION

This module provides a hash whose operations can be subject to access control through a validation
subroutine supplied when the hash is tied. The following hash operations can be controlled by that
subroutine:

=over

=item * CLEAR

=item * DELETE

=item * EXISTS

=item * FETCH

=item * FIRSTKEY

=item * NEXTKEY

=item * SCALAR

=item * STORE

=back

The validation subroutine is called without arguments and its return value is ignored. It should
throw an exception whenever the execution of an operation is not authorized. That exception is
propagated to the caller using the hash.

When the hash is tied, an optional hash reference can be supplied after the validation subroutine.
Its contents are used to initialize the tied hash. If omitted, the tied hash is initially empty.

=head1 SEE ALSO

L<perltie>

=cut

sub TIEHASH {
	my ($class, $access_validator, $base_hash) = @_;

  if(!defined($base_hash)) {
    $base_hash = {};
  }

	return bless({ 'access_validator' => $access_validator, 'underlying_hash' => { %{ $base_hash } } }, $class);
}

sub CLEAR {
	my $self = shift();

	$self->{'access_validator'}->();

	return Tie::StdHash::CLEAR($self->{'underlying_hash'}, @_);
}

sub DELETE {
	my $self = shift();

	$self->{'access_validator'}->();

	return Tie::StdHash::DELETE($self->{'underlying_hash'}, @_);
}

sub EXISTS {
	my $self = shift();

	$self->{'access_validator'}->();

	return Tie::StdHash::EXISTS($self->{'underlying_hash'}, @_);
}

sub FETCH {
	my $self = shift();

	$self->{'access_validator'}->();

	return Tie::StdHash::FETCH($self->{'underlying_hash'}, @_);
}

sub FIRSTKEY {
	my $self = shift();

	$self->{'access_validator'}->();

	return Tie::StdHash::FIRSTKEY($self->{'underlying_hash'}, @_);
}

sub NEXTKEY {
	my $self = shift();

	$self->{'access_validator'}->();

	return Tie::StdHash::NEXTKEY($self->{'underlying_hash'}, @_);
}

sub SCALAR {
	my $self = shift();

	$self->{'access_validator'}->();

	return Tie::StdHash::SCALAR($self->{'underlying_hash'}, @_);
}

sub STORE {
	my $self = shift();

	$self->{'access_validator'}->();

	return Tie::StdHash::STORE($self->{'underlying_hash'}, @_);
}

=head1 AUTHOR

Antoine MarE<0xe9>chal <a.marechal.1994@gmail.com>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Antoine MarE<0xe9>chal <a.marechal.1994@gmail.com>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut

1;
