#!/usr/bin/env perl
use FindBin qw($Bin);
use lib $Bin;
use t_Common qw/oops btw/; # strict, warnings, Carp, etc.
use t_TestCommon ':silent', qw/bug $debug t_ok t_is t_like/; # Test2::V0 etc.
use feature qw/signatures/;

use Data::Dumper::Interp;
$Data::Dumper::Interp::Debug = $debug if $debug;

my $data = [ "LEVEL1a",
             { k2a => "LEVEL2a", k2b => "LEVEL2b"},
             [ "LEVEL2c",
               "LEVEL2d",
               [ "LEVEL3a" ],
               { k3b => "LEVEL3b", k3c => "LEVEL3c",
                 k3d => [ "LEVEL4a",
                          { k5a => "LEVEL5a" },
                          [ "LEVEL5b",
                            [ "LEVEL6a", "LEVEL6b" ]
                          ]
                        ]
               }
             ],
             "LEVEL1b",
           ];

my $max_level = max( (Data::Dumper->new([$data])->Dump =~ /LEVEL(\d++)/g) );
note "max_level=$max_level";

sub checktags($codetail) {
  for my $md (1..$max_level+1) {
    my $code = "visnew->Maxdepth($md)->$codetail";
    my $str = eval $code; oops "$code --> $@" if $@;
    my @tags = sort ($str =~ /(LEVEL\w+)/g);
    note dvis('$codetail $md : '), $str if $md==2;
    my $maxN = 0;
    foreach (@tags) {
      my ($N) = (/(\d+)/) or oops;
      ok($N <= $md, "$codetail with level $N <= $md", $str);
      $maxN = $N if $N > $maxN;
    }
    my $max_expected = min($md, $max_level);
    ok $maxN == $max_expected, "max expected was $max_expected", $str;
    # Now we allow Data::Dumper's 'stringified ref's to be there
    #  unlike $str, qr/'/, "no single quoted stuff", $str;
  }
}

checktags('vis($data)');
checktags('avis("LEVEL0a", $data, "LEVEL0c")');
checktags('hvis(LEVEL0a => $data, k0c => "LEVEL0c")');
checktags('Refaddr(1)->vis($data)');
checktags('Refaddr(1)->avis("LEVEL0a", $data, "LEVEL0c")');

done_testing();
