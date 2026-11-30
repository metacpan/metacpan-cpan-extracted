#!/usr/bin/perl
use strict;
use lib "blib/lib";
use Getopt::WonderBra;
use Nobody::Util;
@ARGV=qw( -a -b a -b b -c -d d -d e );
eex(getopt("ab:cd:",@ARGV));

