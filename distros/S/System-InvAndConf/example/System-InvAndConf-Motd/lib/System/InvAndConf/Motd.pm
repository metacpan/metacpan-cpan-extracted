package System::InvAndConf::Motd;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
# Its collect comes from here, see collect below.
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Motd - an example area, the message of the day, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Read by System::InvAndConf->register_area, which checks it and fits
# the area and its unit in among the built-in ones. It is only a plain
# hash, so it can be read without running anything else here. It may be
# empty, but must be there, as it is what marks this as an area.
#
# The area is named for this module, the last part of it, lower cased,
# so motd. It is collected into $report->{motd}, and its parts are
# wanted by paths such as motd.message.
#   - configs :: The config units, each a hash of...
#       - key :: The unit's key, also the config key handed to it, so the
#         motd key of the config given to System::InvAndConf->plan goes
#         to Motd::Config.
#       - module :: The unit's module.
#       - needs :: Units it needs. It is planned and applied after them,
#         and not applied if one of them failed. A motd does not need
#         users to exist, it is here to show the option.
#       - after, before :: Units it only goes after or before, still
#         applied if one of them failed.
#     Without these, units go in the order of their areas.
our %AREA = ( configs => [ { key => 'motd', module => 'System::InvAndConf::Motd::Config', needs => ['users'] }, ], );

# What an agent, such as DangerNoodle's, reports, as the built-in areas
# give theirs. Each is named for the area, motd_ and more, so it can not
# be one of another area's.
#   - path :: Where its rows are in the report. A part returning a hash,
#     as message does, is one row.
#   - key :: The fields that tell its rows apart, so a changed row is not
#     seen as one removed and another added. path suits, as it only
#     changes along with the OS.
our %SECTIONS = ( motd_message => { path => 'motd.message', key => ['path'] } );

# The inventory parts, collected in this order by the collect it
# inherits. Each is a hash of...
#   - key :: Where it goes, $report->{motd}{KEY}, and its path, motd.KEY.
#   - module :: The module filling it in, only loaded when it is wanted.
#   - method :: What of the module is called, as a class method.
#     Default :: collect
# A part may also have keys, for a module giving several at once, and
# oslvm, for how it reaches a jail or container. See part_entry in
# System::InvAndConf::Area.
our @PARTS = ( { key => 'message', module => 'System::InvAndConf::Motd::Inventory::Message' }, );

=head1 SYNOPSIS

    use System::InvAndConf;

    System::InvAndConf->register_area('System::InvAndConf::Motd');

    my $report = System::InvAndConf->collect( want => ['motd'] );
    # { motd => { message => { path => '/etc/motd', lines => 2, sha256 => '...', text => "..." } }, ... }

    my $plan = System::InvAndConf->plan( config => { motd => { text => "Authorized use only.\n" } } );
    my $result = System::InvAndConf->apply($plan);

=head1 DESCRIPTION

An example of an area added by another distro, as
L<System::InvAndConf/Extending> describes. It does very little on
purpose, so each piece is easy to pick out.

Installing it changes nothing. It has to be registered, via
L<System::InvAndConf/register_area> as above, or with every other
installed area via L<System::InvAndConf/register_installed>. This is so
what a host collects and changes never shifts just because some distro
got installed. Once registered, it is collected, planned, and applied
along with the built-in areas.

It has one inventory part...

- message :: L<System::InvAndConf::Motd::Inventory::Message> reads the
motd and gives its path, text, line count, and hash.

And one config unit...

- motd :: L<System::InvAndConf::Motd::Config> sets the motd to the text
it is given.

=head1 METHODS

=head2 collect

Collects each part in C<@PARTS> and returns a hash ref with a key per
part, holding what that part's C<collect> returned. Every area's entry
point has this method, as it is what L<System::InvAndConf/collect>
calls, and what it returns becomes C<< $report->{motd} >>.

This area does not write it. It is inherited from
L<System::InvAndConf::Area/collect>, which hands C<@PARTS> to
L<System::InvAndConf::Area/collect_parts> under the area's key, so parts
are collected and skipped the same way in every area. An area needing
more, such as leaving itself out in a container, would write its own
and call that one via C<SUPER::collect>.

It takes the same options as C<collect_parts>, such as C<want>, to
collect only some parts, and C<os>, which is handed to every part.

A part that returns undef or dies is left out, and its path, such as
C<motd.message>, put in the report's C<skipped>, with the error in
C<errors> if it died. Those are in the whole report, not what this
returns, so to see them pass C<collected>, the report being built, as
C<System::InvAndConf-E<gt>collect> does.

    my $motd = System::InvAndConf::Motd->collect;
    # { message => { path => '/etc/motd', lines => 2, sha256 => '...', text => "..." } }

=cut

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU Lesser General Public License, Version 2.1, February 1999

=cut

1;
