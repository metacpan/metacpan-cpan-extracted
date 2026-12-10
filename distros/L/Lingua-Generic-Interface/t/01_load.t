#!/usr/bin/perl -w

use v5.20;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 6;

use_ok('Lingua::Generic::Interface');
use_ok('Lingua::Generic::Interface::Base');
use_ok('Lingua::Generic::Interface::Element');
use_ok('Lingua::Generic::Interface::Word');
use_ok('Lingua::Generic::Interface::Fragment');
use_ok('Lingua::Generic::Interface::Modifier');

exit 0;
