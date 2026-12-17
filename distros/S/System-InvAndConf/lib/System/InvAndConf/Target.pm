package System::InvAndConf::Target;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Target - where something is looked at or changed, the host, a jail, a machine, or a root

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Target;

    my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(jail machine) );
    if ( System::InvAndConf::Target::is_host($target) ) {
        ...
    }

=head1 DESCRIPTION

What takes a C<target> takes a hash ref of one of these, those it takes
saying which...

- (empty) :: The host itself. The default, also given as undef.

- jail :: A running FreeBSD jail's name or ID, reached from the host via
its own tools, such as C<jexec>, C<pkg -j>, or C<service -j>.

- machine :: A systemd machine, such as a nspawn container, reached via
C<systemctl -M>.

- root :: A path the host's own tools are pointed at, such as a
container's C</proc/$pid/root> or a jail's root.

A jail and a machine are never given together. Packages takes a jail
and a root together, see L<System::InvAndConf::Packages::Target>.

=head1 FUNCTIONS

=head2 normalize

Checks a target and returns it as a new hash ref, empty for the host,
keys given as undef left out. Dies if it is not a hash ref, has a key
not allowed, gives both a jail and a machine, names a jail or machine
not valid as from L<System::InvAndConf::Util/valid_jail_name>, or has a
root that is not an absolute path. A root of only C</> is the host's, so
is left out.

- target :: The target, or undef for the host.

- allowed :: The keys taken, of C<jail>, C<machine>, and C<root>.

    normalize( undef, 'jail' );                          # {}
    normalize( { jail => 'www' }, qw(jail machine) );    # { jail => 'www' }
    normalize( { root => '/' }, qw(root jail) );         # {}
    normalize( { machine => 'web' }, 'jail' );           # dies, unknown target key machine

=cut

sub normalize {
	my ( $target, @allowed ) = @_;

	return {}                                 if !defined($target);
	die( 'target must be a hash ref' . "\n" ) if ref($target) ne 'HASH';
	my %allowed = map { $_ => 1 } @allowed;
	my %normal;
	foreach my $key ( sort( keys( %{$target} ) ) ) {
		die( 'unknown target key ' . $key . "\n" ) if !$allowed{$key};
		next                                       if !defined( $target->{$key} );
		$normal{$key} = $target->{$key};
	}
	die("a target may only be one of jail or machine\n") if defined( $normal{jail} ) && defined( $normal{machine} );
	foreach my $key ( grep { defined( $normal{$_} ) } qw(jail machine) ) {
		die( $key . ' name "' . $normal{$key} . "\" is not valid\n" )
			if !System::InvAndConf::Util::valid_jail_name( $normal{$key} );
	}
	if ( defined( $normal{root} ) ) {
		die( 'root "' . $normal{root} . "\" is not an absolute path\n" ) if $normal{root} !~ m{\A/};
		delete( $normal{root} )                                         if $normal{root} =~ m{\A/+\z};
	}

	return \%normal;
} ## end sub normalize

=head2 is_host

Returns 1 if a target from L</normalize> is the host itself, else 0.

    is_host( {} );                  # 1
    is_host( { jail => 'www' } );    # 0

=cut

sub is_host {
	my ($target) = @_;

	return %{$target} ? 0 : 1;
}

1;
