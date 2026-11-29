#!/usr/bin/perl
use strict;
use warnings;
use Pod::Literate;
my $indexing=1;
if($ARGV[0]&&($ARGV[0] eq '--noindex')) { $indexing=0; shift(@ARGV) }
my $parser=Pod::Literate->new(noindex=>!$indexing);
$parser->accept_targets('literate','literate:command');
$parser->accept_codes('D');
$parser->expand_verbatim_tabs(0);
$parser->parse_from_file(shift(@ARGV));

