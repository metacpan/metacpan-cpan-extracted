#!/usr/bin/env perl
use strict;
use warnings;

# Creates, reads, updates, lists and deletes a secret named
# PERL_SDK_QUICKSTART_<timestamp> at / in the dev environment.
#
#   export INFISICAL_UNIVERSAL_AUTH_CLIENT_ID=...
#   export INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET=...
#   perl -Ilib examples/quickstart.pl <project-id> [site-url]

use Infisical::SDK;

my ( $project_id, $site_url ) = @ARGV;
die "usage: $0 <project-id> [site-url]\n" unless $project_id;

my $infisical = Infisical::SDK->new( $site_url ? ( site_url => $site_url ) : () )->auth->universal_auth->login;

my %location = ( project_id => $project_id, environment => 'dev' );
my $name     = 'PERL_SDK_QUICKSTART_' . time;

my $created = $infisical->secrets->create( %location, secret_name => $name, secret_value => 'hello' );
printf "created %s (version %d)\n", $created->secret_key, $created->version;

my $updated = $infisical->secrets->update( %location, secret_name => $name, secret_value => 'hello again' );
printf "updated %s (version %d)\n", $updated->secret_key, $updated->version;

my $fetched = $infisical->secrets->get( %location, secret_name => $name );
printf "fetched %s = %s\n", $fetched->secret_key, $fetched->secret_value;

my @secrets = $infisical->secrets->list(%location);
printf "dev has %d secrets at /\n", scalar @secrets;

my $deleted = $infisical->secrets->delete( %location, secret_name => $name );
printf "deleted %s\n", $deleted->secret_key;
