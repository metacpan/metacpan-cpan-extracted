#!/usr/bin/env perl
use strict;
use warnings;

# Loads every secret in a folder (and its subfolders) into the environment,
# then runs a command with them, like "infisical run". Set INFISICAL_SITE_URL
# when not using Infisical Cloud.
#
#   perl -Ilib examples/run-with-secrets.pl <project-id> <environment> <path> -- <command...>
#   perl -Ilib examples/run-with-secrets.pl 1b2c... prod /backend -- bin/server --port 8080

use Infisical::SDK;

my ( $project_id, $environment, $path, $separator, @command ) = @ARGV;
die "usage: $0 <project-id> <environment> <path> -- <command...>\n"
    unless $project_id && $environment && $path && ( $separator // q{} ) eq '--' && @command;

my %options = $ENV{INFISICAL_SITE_URL} ? ( site_url => $ENV{INFISICAL_SITE_URL} ) : ();

Infisical::SDK->new(%options)->auth->universal_auth->login->secrets->list(
    project_id    => $project_id,
    environment   => $environment,
    secret_path   => $path,
    recursive     => 1,
    attach_to_env => 1,
);

exec { $command[0] } @command or die "Cannot run $command[0]: $!\n";
