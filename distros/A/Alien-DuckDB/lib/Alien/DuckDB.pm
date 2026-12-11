package Alien::DuckDB;

use strict;
use warnings;
use parent qw( Alien::Base );
use 5.008004;

our $VERSION = '0.043';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <duckdb.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::DuckDB - Find or build the DuckDB C library for Perl

=head1 VERSION

Version 0.043

=head1 SYNOPSIS

    use Alien::DuckDB;

    # With FFI::Platypus:
    use FFI::Platypus;
    my $ffi = FFI::Platypus->new;
    $ffi->lib(Alien::DuckDB->dynamic_libs);

    # With ExtUtils::MakeMaker (pre-compiled XS):
    use ExtUtils::MakeMaker;
    WriteMakefile(
        NAME => 'My::Binding',
        INC  => Alien::DuckDB->cflags,
        LIBS => [ Alien::DuckDB->libs ],
    );

    # With Inline::C / Inline::CPP / Inline::Pdlpp:
    use Inline with => 'Alien::DuckDB';

=head1 DESCRIPTION

This distribution provides DuckDB so that it can be used by other Perl
distributions that require it. DuckDB is an in-process SQL OLAP database
management system that provides fast analytics on large datasets.

C<Alien::DuckDB> first looks for a system installation of C<libduckdb> (via
C<pkg-config>, standard system paths, Homebrew on macOS, or vcpkg/MSYS2 on
Windows). If no system installation is found, it downloads and installs the
official pre-built DuckDB binaries for Linux (x86_64, aarch64), macOS
(Universal), or Windows (x86_64, i386).

=head1 METHODS

=head2 version

    my $version = Alien::DuckDB->version;

Returns the version of the installed DuckDB library.

=head2 cflags

    my $cflags = Alien::DuckDB->cflags;

Returns the compiler flags needed to compile against the DuckDB library.

=head2 libs

    my $libs = Alien::DuckDB->libs;

Returns the linker flags needed to link against the DuckDB library.

=head2 dynamic_libs

    my @libs = Alien::DuckDB->dynamic_libs;

Returns a list of dynamic libraries that make up DuckDB. This is the
recommended way to use DuckDB via FFI.

=head2 Inline

    use Inline with => 'Alien::DuckDB';

Returns C<AUTO_INCLUDE> (C<< #include <duckdb.h> >>), C<INC>, and C<LIBS> for
use with L<Inline::C>, L<Inline::CPP>, and L<Inline::Pdlpp>.

=head1 ENVIRONMENT

=over 4

=item C<ALIEN_DUCKDB_VERSION>

Override the DuckDB release version downloaded during a C<share> install
(default: C<1.5.4>, which publishes C<libduckdb-linux-{amd64,arm64}.zip>,
C<libduckdb-osx-universal.zip>, and C<libduckdb-windows-{amd64,i386}.zip>).

=back

=head1 SEE ALSO

=over 4

=item L<Alien>

=item L<Alien::Base>

=item L<FFI::Platypus>

=item L<https://duckdb.org/>

=item L<https://github.com/duckdb/duckdb>

=back

=head1 AUTHORS

Chris Prather E<lt>chris@prather.orgE<gt>

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2024-2026 Chris Prather and Google LLC.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
