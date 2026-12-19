package PETSGI;

use strict;
use warnings;

our $VERSION = '0.002';

sub run {
    my ($class, %args) = @_;

    my $app = $args{app} or die "PETSGI->run requires app\n";
    my $binding = $args{binding} or die "PETSGI->run requires binding\n";

    if (!ref $binding) {
        my %class_for = (
            'petdisk-max' => 'PETSGI::Binding::PETdiskMax',
            'meatloaf'    => 'PETSGI::Binding::Meatloaf',
        );
        my $binding_class = $class_for{lc $binding}
            or die "unknown PETSGI binding: $binding\n";
        eval "require $binding_class; 1" or die $@;
        $binding = $binding_class->new;
    }

    require PETSGI::Adapter::CGITiny;
    return PETSGI::Adapter::CGITiny->run(
        %args,
        app     => $app,
        binding => $binding,
    );
}

sub run_x16_pages {
    my ($class, %pages) = @_;
    my $minimum = delete $pages{minimum_loader} // 2;
    require PETSGI::Adapter::X16CGI;
    return PETSGI::Adapter::X16CGI::run(\%pages, $minimum);
}

1;

__END__

=head1 NAME

PETSGI - CGI-first gateway framework for native Commodore applications

=head1 GETTING STARTED

PETSGI lets a Perl application serve generated Commodore BASIC programs
and data through CGI. A PET can request a file from a virtual disk.
A Commander X16 can fetch a new executable page when you choose a menu
item. The Perl application runs on the server.

Try L<PETSGI::Manual::QuickStart> to generate your first PET program
locally. The example below is a CGI for the X16 serial card.

=head1 BETA STATUS

PETSGI 0.002 is a beta release. Keywords may be added, renamed, or removed.
Their meaning and the steps for setting up an application may change from
release to release. Check F<Changes> and the documentation for the version
you install.

=head1 WHY PETSGI?

PETSGI is a play on PSGI, PAGI, and PETSCII. PSGI and PAGI lend the
name its Perl gateway reference. PETSCII supplies the Commodore
connection. In the X16 example, a Perl CGI answers an HTTP request
with tokenized BASIC that the client loads and runs.

=head1 SYNOPSIS

  #!/usr/bin/perl
  use strict;
  use warnings;
  use PETSGI;
  use PETSGI::Page qw(page text);

  PETSGI->run_x16_pages(
      hello => sub { page { text 'HELLO WORLD'; } },
  );

Install this script in a Perl CGI directory and enter its HTTP URL
in the X16 loader. See L<PETSGI::Manual::Deployment> for the interpreter,
include path, web server and emulator setup.

=head1 SHARED APPLICATIONS

See L<PETSGI::Manual::QuickStart> for a resource-based application.
The conference example uses C<PETSGI::App::Conference> and separates the
same Perl views from the machine target and access method. See
L<PETSGI::Manual::Extending> for new targets, bindings and program
sources, and L<PETSGI::Manual::AgenticDevelopment> for agent-assisted
development and verification.

=head1 DESCRIPTION

PETSGI separates application and page descriptions from transport and
target-specific rendering. The reference deployment uses L<CGI::Tiny>
on Apache. Operation dispatch uses L<Dispatch::Fu> and small data
objects use L<Util::H2O::More>.

The executable-page demo was tested in the Commander X16 emulator with
the R49 ROM and serial-network overlay. The examples include a program
catalog, a Wikipedia reader, a reader for installed Perl POD, and Readings.
The PET 4032 examples include a pilot and two Santa CGIs. One is
read-only. The other accepts sequential writes through an opt-in
firmware path tested in modified VICE. Physical PETdisk MAX writes
remain unverified. The X16 form examples use HTTP POST. The optional
SQLite demos are for fictional data and have no authentication.
See L<PETSGI::Manual::Deployment> for requirements and limitations.

=head1 DOCUMENTATION

=over 4

=item L<PETSGI::Manual::Keywords>

The page, navigation and reader keyword reference.

=item L<PETSGI::Manual::Cookbook>

Recipes for executable BASIC pages, menus and readers.

=item L<PETSGI::Manual::Deployment>

Module requirements and setup on shared hosting and Apache.

=back

=head1 AUTHOR

Brett Estrade E<lt>oodler@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Brett Estrade. The Perl library is distributed under
the same terms as Perl 5 itself. The example CGI entry points include
their own MIT notices. Third-party material retains its original terms.

=cut
