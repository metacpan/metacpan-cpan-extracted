package Monitoring::Sneck::DangerNoodle::App::Command::slug;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
# Named first in @ISA, so its opt_spec and actions win over the defaults
# in Monitoring::Sneck::DangerNoodle::App::Command.
use base 'Monitoring::Sneck::DangerNoodle::App::Named';
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::slug - manage slugs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle slug list
    dangernoodle slug show <name>
    dangernoodle slug create <name> [-d <description>]
    dangernoodle slug edit <name> [-d <description>] [-n <new name>]
    dangernoodle slug delete <name>
    dangernoodle slug history <name|id>

=cut

sub abstract { return 'manage slugs' }

sub usage_desc { return '%c slug <list|show|create|edit|delete|history> [name] %o' }

sub kind { return 'slug' }

1;
