#!/usr/bin/env perl

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Most;
use Test::Needs 'Test::Prereq';

Test::Prereq->import();

# Optional modules: loaded through Test::Needs, a guarded require or only on
# Windows, and skipped when they're not installed
my @optional = qw(
	CGI::IDS CGI::Untaint CHI Log::Any Log::Any::Adapter Log::Log4perl
	Test::DependentModules Test::NoShadow Win32
);

# Core modules, which this version of Test::Prereq doesn't filter out itself
my @core = qw(English base constant);

prereq_ok(undef, [@optional, @core]);
