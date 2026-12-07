package PXDE;

use v5.36;

our $VERSION = '0.001';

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

This module marks the PXDE project and provides its version. It does
not start a desktop session or install the other parts of PXDE.
The desktop is still under development.

=head1 REQUIREMENTS

Linux and Perl 5.36 or newer. This distribution has no non-core Perl
dependencies.

=head1 DESIGN

PXDE uses native XCB bindings to talk to X11, Linux::Event to handle
events, and RmlUi with SDL3 and OpenGL to draw its user interfaces.
Not every component needs all of these libraries.

=head1 PROJECT COMPONENTS

These repositories contain separate projects. Some are still under
development and may not yet be available on CPAN.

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

=back

An application launcher is also planned.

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
