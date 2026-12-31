package Alien::RiceMath;

use 5.020;
use strict;
use warnings;

use Carp           qw(croak);
use File::Basename qw(dirname);
use File::Find     qw(find);
use File::Spec     ();

our $VERSION = 'v0.2.0';

# Tests set another share folder with set_share_dir.
my $share_override;

sub set_share_dir {
    my ( $class, $dir ) = @_;
    $share_override = $dir;
    return $class;
}

sub share_dir {
    return $share_override if defined $share_override;
    my $module = $INC{'Alien/RiceMath.pm'} // croak 'Alien::RiceMath is not loaded';
    return File::Spec->catdir( dirname( dirname($module) ), qw(auto share dist Alien-RiceMath) );
}

sub _is_library {
    my ($path) = @_;
    return $path =~ m{[.](?:so(?:[.][0-9]+)*|dylib|dll)\z}xms ? 1 : 0;
}

sub dynamic_libs {
    my $dir = share_dir();
    my @libs;
    return @libs if !-d $dir;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                push @libs, $File::Find::name
                    if -f $File::Find::name && _is_library($File::Find::name);
            },
        },
        $dir
    );
    my @sorted = sort @libs;
    return @sorted;
}

sub library_for {
    my ( $class, $stem ) = @_;
    return if !defined $stem || $stem eq q{};
    for my $path ( $class->dynamic_libs ) {
        my $name = ( File::Spec->splitpath($path) )[2];
        return $path
            if $name =~ m{\A (?:lib)? \Q$stem\E [.] (?:so(?:[.][0-9]+)*|dylib|dll) \z}xms;
    }
    return;
}

1;

__END__

=head1 NAME

Alien::RiceMath - prebuilt C libraries of the ricemath modules

=head1 SYNOPSIS

    use Alien::RiceMath;
    my @all  = Alien::RiceMath->dynamic_libs;
    my $path = Alien::RiceMath->library_for('ricemath_aero_basic_capi');

=head1 DESCRIPTION

The install step downloads the prebuilt C library archives of the ricemath
modules for this platform, checks the sha256 of each archive, and puts the
libraries in the share folder. Set C<ALIEN_RICEMATH_ARCHIVES> to a folder to
install from archives without a network.

=head1 METHODS

=head2 dynamic_libs

Returns the full paths of every installed library.

=head2 library_for

Returns the path of the one library with the given file stem, or nothing.

=head2 share_dir

Returns the share folder.

=head1 LICENSE

MIT or Apache-2.0.

=cut
