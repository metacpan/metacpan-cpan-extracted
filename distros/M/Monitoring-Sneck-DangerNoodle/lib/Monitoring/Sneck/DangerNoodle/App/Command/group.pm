package Monitoring::Sneck::DangerNoodle::App::Command::group;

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

Monitoring::Sneck::DangerNoodle::App::Command::group - manage groups

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle group list
    dangernoodle group show <name>
    dangernoodle group create <name> [-d <description>]
    dangernoodle group edit <name> [-d <description>] [-n <new name>]
    dangernoodle group delete <name>
    dangernoodle group history <name|id>

=head1 DESCRIPTION

A group can only be deleted once no instance uses it as a primary or
secondary group.

=cut

sub abstract { return 'manage groups' }

sub usage_desc { return '%c group <list|show|create|edit|delete|history> [name] %o' }

sub kind { return 'group' }

1;
