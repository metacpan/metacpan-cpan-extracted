package PETSGI;

use strict;
use warnings;

our $VERSION = '0.008';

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
A Commander X16 can fetch and run a new executable page through its
serial network card or a Meatloaf IEC device. The Perl application runs
on the server; the client runs the BASIC it receives.

Try L<PETSGI::Manual::QuickStart> to generate your first PET program
locally, or visit L<http://petsgi.org/shared-hosting/> for downloadable
single-file CGI examples that need no CPAN installation on the hosting
account. The synopsis below is a CGI for the X16 serial card.

On a stock Commodore 64 Ultimate or a C64 with Ultimate-II+, use
L<PETSGI-UCI.PRG|https://petsgi.org/uci/> to run CGI-generated BASIC V2
programs in RAM. Install via FTP or load the disk image. PETSGI.PRG
uses the same network to fetch data, display pages and submit forms.
See L<PETSGI::Manual::Ultimate> for installation and hardware tests.

=head1 BETA STATUS

PETSGI 0.008 is a hardware preview. Keywords may be added, renamed, or removed.
Their meaning and the steps for setting up an application may change from
release to release. Check F<Changes> and the documentation for the version
you install.

The native C128 Santa and Guestbook examples work without a RAM
expansion unit (REU). Their optional C<CACHE.PRG> clients use an
embedded 8502 routine to fetch, validate and display list pages across
BASIC LOADs in 40 or 80 columns. Enabling the cache overwrites 16 KiB
of REU bank 0 (C<$C000-$FFFF>). Use only a disposable region. See
L<PETSGI::Manual::Meatloaf> for the opt-in procedure, read-only
C<REUBENCH.PRG> diagnostic and hardware tests. The Meatloaf firmware
and IEC protocol are unchanged.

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

Applications can expose virtual disk resources or executable entry points.
The same application model can serve more than one machine or network
interface. Machine targets supply BASIC load addresses and display
constraints; access bindings map disk operations to HTTP requests.

C<PETSGI::Page> supplies the page DSL for text, navigation and other
reusable descriptions. For machine-specific BASIC, use
C<PETSGI::BASIC::Program-E<gt>lines> with numbered source, including Perl
heredocs. See L<PETSGI::Manual::Keywords>.

=head1 EXAMPLES AND TESTED PLATFORMS

=over 4

=item Commander X16 / serial network card

Executable-page demonstrations tested in the R49 emulator with its
serial-network overlay include the program catalog, Wikipedia and POD
readers, Readings, Conference Talk and Christmas applications.

=item Commodore PET 4032 / PETdisk MAX

The examples include a read-only file service, conference and Christmas
pilot, read-only and writable Santa, and a guestbook. Native sequential
writes have been tested with the modified VICE emulator's opt-in firmware
path. Physical PETdisk MAX write support remains unverified.

=item Commander X16 / Meatloaf IEC

Native LOAD/RUN, executable pages, and HTTP/IEC Santa and Guestbook form
operations were exercised in the R49 emulator's Meatloaf compatibility
device. The conference disk remains available at its explicit directory
URL. This emulator integration is not the official ESP32 firmware.

=item Additional experimental IEC targets

VIC-20 (unexpanded), C64, C64 Ultimate in C64-compatible mode, and
C128 in native mode have hello, conference, status and
non-persistent read/write diagnostics. Their HTTP contracts and
generated PRGs are tested; physical interoperability is unverified.
C64/GO64 and native C128 also have Santa and Guestbook forms; the native
C128 adapts to 40/80 columns. Stock VICE tests exercise the BASIC
client separately from the Meatloaf transport. The range responses work
around a split-read corruption observed on physical hardware. Santa's C64 edition includes a festive ledger, letter
and workshop; both native C128 displays and C64 lists support partial
screen repaint on cursor movement. Stock VICE fixtures verify LOAD and
form routing to IEC device 10 with a separate device 8 disk unchanged.
For setup, see L<PETSGI::Manual::Meatloaf>. The source archive includes
F<docs/HARDWARE-TESTING.md> with physical acceptance commands.

=back

The optional SQLite Santa and Guestbook examples share application
models across interfaces. They are unauthenticated demonstrations,
not suitable for sensitive data. The base installation works without
DBI or DBD::SQLite. See L<PETSGI::Manual::Meatloaf> and
L<PETSGI::Manual::Deployment> for requirements and limitations.

=head1 DEPLOYMENT AND SINGLE-FILE EXAMPLES

You can deploy PETSGI applications on an ordinary Perl CGI host.
Perl 5.16 or newer is required; the reference server uses Perl 5.38.2.
The L<application directory|http://petsgi.org/> lists native CGI URLs,
machine-specific instructions, and client downloads. The L<network
device directory|http://petsgi.org/devices/> describes each device,
its HTTP interface, upstream project and technical wiki.

The L<shared-hosting guide|http://petsgi.org/shared-hosting/#examples>
offers 28 curated single-file CGI examples with reviewed pure-Perl
dependencies embedded, including the Meatloaf and PETdisk MAX file
services. The two file services require a configured file directory and
default to read-only. The source distribution includes the editable
CGIs, application assets and F<tools/pack-examples.pl> to regenerate
those examples. A general-purpose single-file application generator is
planned but has not been released. Module installation alone does not
install the CGI scripts or deploy the website.

See L<PETSGI::Manual::Deployment> for permissions, HTTP and HTTPS
limitations, shared-hosting setup and the Apache reference configuration.

=head1 DOCUMENTATION

=over 4

=item L<PETSGI::Manual::QuickStart>

An offline first program and the upload-only shared-hosting starter.

=item L<PETSGI::Manual::Keywords>

The page, navigation and reader keyword reference.

=item L<PETSGI::Manual::Cookbook>

Recipes for executable BASIC pages, menus and readers.

=item L<PETSGI::Manual::Ultimate>

C64 Ultimate and C64 with Ultimate-II+. Native TCP, optional Conference
cache, server setup, Guestbook attribution and physical checks.

=item L<PETSGI::Manual::Meatloaf>

Experimental Meatloaf wire protocol, CGI development, fixtures and forms.

=item L<PETSGI::Manual::Deployment>

Module requirements and setup on shared hosting and Apache.

=item L<PETSGI::Manual::Extending>

Target, binding and response source extension points.

=item L<PETSGI::Manual::AgenticDevelopment>

Human-directed application development with AI assistance and verification.

=back

=head1 AUTHOR

Brett Estrade E<lt>oodler@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Brett Estrade. The Perl library is distributed under
the same terms as Perl 5 itself. The example CGI entry points include
their own MIT notices. Third-party material retains its original terms.

=cut
