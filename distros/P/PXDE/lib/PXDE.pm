package PXDE;

use v5.36;

our $VERSION = '0.002';

sub requirements ($class) {
    return {
        'PXDE::XCB'          => '0.002',
        'PXDE::X11'          => '0.004',
        'PXDE::DesktopEntry' => '0.001',
        'PXDE::IconTheme'    => '0.002',
        'PXDE::Service'      => '0.001',
        'PXDE::Panel'        => '0.01',
        'PXDE::Launcher'     => '0.001',
        'PXDE::Session'      => '0.001',
        'Linux::Event'       => '0.121',
        'RmlUi'              => '0.06',
    };
}

1;

__END__

=head1 NAME

PXDE - A Perl-based Linux desktop environment for X11

=head1 SYNOPSIS

    use PXDE;
    say $PXDE::VERSION;

=head1 DESCRIPTION

PXDE is a desktop environment for Linux and X11. Most of its code is
written in Perl. Its goal is to provide a simple, fast desktop with
small parts that can be developed and tested on their own.

Installing PXDE through CPAN installs the Perl libraries for the desktop.
Loading this module does not start programs or change settings.

=head1 INSTALL

    cpanm PXDE

This installs the Perl parts of the desktop. Use your Linux package
manager to install any missing system programs or libraries.

=head1 REQUIREMENTS

Linux and Perl 5.36 or newer. A full desktop needs X11, XFWM4,
OpenGL and a user D-Bus session. CPAN installs Perl modules, not system
packages.

=head1 METHODS

=head2 requirements

    my $versions = PXDE->requirements;

Return a new hash reference of the lowest supported version of each
required module. The keys are module names and the values are version
strings. This does not load the modules.

=head1 DESIGN

PXDE uses native XCB bindings to talk to X11, Linux::Event to handle
events, and RmlUi with SDL3 and OpenGL to draw its user interfaces.
Not every component needs all of these libraries.

=head1 PROJECT COMPONENTS

These projects are released separately. PXDE brings them together.

=over 4

=item * L<PXDE::XCB repository|https://github.com/haxmeister/perl-PXDE-XCB>

Native XCB bindings for Perl.

=item * L<PXDE::X11 repository|https://github.com/haxmeister/perl-PXDE-X11>

X11 desktop integration.

=item * L<PXDE::DesktopEntry repository|https://github.com/haxmeister/perl-PXDE-DesktopEntry>

Read and find desktop application entries.

=item * L<PXDE::IconTheme repository|https://github.com/haxmeister/perl-PXDE-IconTheme>

Find icons using Freedesktop icon themes.

=item * L<PXDE Panel repository|https://github.com/haxmeister/PXDE-Panel>

The desktop panel and taskbar.

=item * L<PXDE::Service repository|https://github.com/haxmeister/perl-PXDE-Service>

Share app lists, icons and X11 state.

=item * L<PXDE::Launcher repository|https://github.com/haxmeister/perl-PXDE-Launcher>

Find and launch apps.

=item * L<PXDE::Session repository|https://github.com/haxmeister/perl-PXDE-Session>

Start, watch and stop the desktop session.

=back

=head1 COMMAND LINE

    pxde --version
    pxde --components
    pxde --doctor
    pxde --setup
    pxde --session --check
    pxde --session
    pxde --logout

Use C<--components> to list the Perl modules and their versions.
Use C<--doctor> to check modules, programs, and login settings. It
returns exit status 1 if a required check fails. It does not test X11
or OpenGL rendering.

Use C<--setup> to create a session.json file and a sample pxde.desktop
file in your PXDE settings folder. Setup keeps existing files. It does
not change your login manager. Use C<--session --check> to see the
settings without starting the desktop.

Start PXDE only on a fresh X11 display. Use C<--logout> from inside
that session to stop it. The login screen entry must be installed by
hand. Real login through a display manager still needs testing.

To try PXDE in a window on your current desktop, see the Xephyr helper
in the GitHub repository. It is not included in the CPAN archive.

See L<PXDE::Setup> and the README for more help.

=head1 NAMESPACE POLICY

PXDE and PXDE::* are intended for the official PXDE project.
Please discuss new modules in this namespace with the project
maintainers before publishing them to CPAN. This request is a
project convention, not a claim of PAUSE permissions for every
possible package name.

=head1 SUPPORT

Source code and issue tracker:

L<https://github.com/haxmeister/perl-PXDE>

=head1 AUTHOR

Joshua S. Day

=head1 LICENSE

Copyright (c) 2026 Joshua S. Day.

This software is released under the MIT license. See LICENSE for
the full license text.

=cut
