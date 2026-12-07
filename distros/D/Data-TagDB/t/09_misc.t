#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 2;

use_ok('Data::TagDB::WellKnown');

ok(scalar(Data::TagDB::WellKnown->known(':all')) > 1, 'Can call known() on Data::TagDB::WellKnown');

exit 0;
