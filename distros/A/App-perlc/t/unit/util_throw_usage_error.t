#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 1;

use App::perlc::UsageError;
use App::perlc::Util qw(throw_usage_error);

my $error = dies { throw_usage_error('bad option') };

is( App::perlc::UsageError->caught($error) && "$error", 'bad option', 'throws a usage error with the message' );
