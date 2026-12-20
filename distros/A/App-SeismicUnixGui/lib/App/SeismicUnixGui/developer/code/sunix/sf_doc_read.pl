#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/../../../../..";
use App::SeismicUnixGui::developer::code::sunix::sfdoc;

die "Usage: $0 [sfprogram]\n" if @ARGV > 1;
my $program = $ARGV[0] // 'sfget';
my $doc = App::SeismicUnixGui::developer::code::sunix::sfdoc->new;
my $params = $doc->parameters($doc->read_document($program));
for my $i (0 .. $#{$params->{_names}}) {
    print "$params->{_names}[$i]=$params->{_values}[$i]\n";
}
