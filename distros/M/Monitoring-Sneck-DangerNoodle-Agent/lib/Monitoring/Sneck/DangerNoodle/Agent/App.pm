package Monitoring::Sneck::DangerNoodle::Agent::App;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use App::Cmd::Setup -app;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App - App::Cmd app for agent_dangernoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::App;
    Monitoring::Sneck::DangerNoodle::Agent::App->run;

=head1 DESCRIPTION

See L<agent_dangernoodle> for usage.

=head1 GLOBAL OPTIONS

- --base-dir, -b :: The base dir. Defaults to
C<DANGERNOODLE_AGENT_BASE_DIR> or C</var/db/dangernoodle_agent>.

=cut

sub global_opt_spec {
	return ( [ 'base-dir|b=s', 'base dir', { default => $ENV{DANGERNOODLE_AGENT_BASE_DIR} } ], );
}

1;
