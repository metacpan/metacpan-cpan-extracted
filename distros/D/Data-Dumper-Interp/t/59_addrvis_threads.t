#!/usr/bin/env perl
use FindBin qw($Bin);
use lib $Bin;

use t_Common qw/oops/; # strict, warnings, Carp, etc.
use t_TestCommon ':silent', # Test2::V0 etc.
                  qw/bug displaystr timed_run
                     mycheckeq_literal mycheck @quotes
                     $debug/;
#use feature qw/signatures/;
use experimental qw/signatures/;

use t_DDITestUtil qw/test_addrvis test_addrvis_result parse_addrvis_result
                     get_addrvis_ndigits set_addrvis_ndigits
                     get_addrvis_seen get_addrvis_dec_abbrs
                     get_addrvis_HEX_FIRST get_addrvis_NDIG_USES_HEX
                     get_addrvis_USING_THREADS_SHARED /;

use Scalar::Util qw(refaddr);
use List::Util qw(shuffle);
use Math::BigInt;

# NB D:D:I is already loaded via t_Common
use threads;
use threads::shared;

use Data::Dumper::Interp qw/:all alvis addrvis_digits addrvis_forget/;
$Data::Dumper::Interp::Foldwidth = 0;  # no folding

#$Data::Dumper::Interp::Debug = 1;

use Test2::Require::Threads; # skip entire test if threads is not enabled

$SIG{SEGV} = sub{ confess "Caught segfault" };

ok(get_addrvis_USING_THREADS_SHARED, "threads::shared support enabled in DDI");

my $href = { "zort" => 12345 };
my $unshared_var = 111;
my $ref_to_unshared = \$unshared_var;
my $shared_var :shared = 222;
my $ref_to_shared = \$shared_var;

my $shared_cloned_var = shared_clone $href;


like(dvis('dvis: $ref_to_unshared $ref_to_shared $shared_cloned_var $href'),
     "dvis: ref_to_unshared=\\111 ref_to_shared=\\222 shared_cloned_var={zort => 12345} href={zort => 12345}");

sub count_digits($str) {
  my (undef, $dec, $hex, $shared_dec, $shared_hex) = parse_addrvis_result($str);
  oops "expecting shared mark in '$str'\n" unless defined $shared_dec;
  oops "Unequal digit counts in '$str'\n" unless length($dec) == length($hex); # WRONG??
  return get_addrvis_NDIG_USES_HEX() ? length($hex) : length($dec);
}

sub lower_n_hexdigits($str, $ndig) {
  my (undef, $dec, $hex, $shared_dec, $shared_hex) = parse_addrvis_result($str);
  oops unless length($hex) >= $ndig;
  return substr($hex,-$ndig,$ndig)
}

addrvis_forget();
set_addrvis_ndigits(1);
note "1d: dvisr(ref_to_unshared) = ",visnew->dvisr('$ref_to_unshared'), "\n";
note "1d: dvisr(ref_to_shared) = ",visnew->dvisr('$ref_to_shared'), "\n";
note "1d: addrvis(ref_to_unshared) = ",u(addrvis($ref_to_unshared)), "\n";
note "1d: addrvis(ref_to_shared) = ",u(addrvis($ref_to_shared)), "\n";
note "1d: addrvis(shared_cloned_var) = ",u(addrvis($shared_cloned_var)), "\n";
note "1d: addrvis(href) = ",u(addrvis($href)), "\n";
{ my @items;
  my $MAX_ITEMS = 100;
  addrvis_forget();
  set_addrvis_ndigits(1);
  my $prev_ndig = get_addrvis_ndigits;
  my @prev_got;
  for my $ni (0..$MAX_ITEMS-1) {
    #note dvis '--- $ni ---\n';
    # Re-check that previous items have not changed
    for my $ri (0..$ni-1) {
      my $num_entries = @{[keys %{ get_addrvis_dec_abbrs() }]};
      # Now there are *2* entries per value: refaddr and shared-id
      oops dvis '$ri Expecting $ni entries (not $num_entries): $addrvis_dec_abbrs'
        unless $num_entries == $ni*2;
      my $got = addrvis($items[$ri]);
      oops dvis '$ri $got $prev_got[$ri] $prev_ndig'
        unless $got eq $prev_got[$ri] and count_digits($got) == $prev_ndig;
    }
    oops unless @items == $ni;
    my $new_item = shared_clone $href;
    push @items, $new_item;
    my $new_got = addrvis($items[$ni]);
    push @prev_got, $new_got;
    my $ndig = count_digits($new_got);
    if ($ndig != $prev_ndig) {
      note ivis 'Multi-digit jump from $prev_ndig to $ndig digits. $new_got\n'
        unless $ndig == $prev_ndig+1;
      # Verify that old values did not get corrupted
      for my $ri (0..$#prev_got) {
        my $newg = addrvis($items[$ri]);
        oops dvis '$ri '.$items[$ri].' $newg $prev_got[$ri] $prev_ndig'
                 .'\n ${\lower_n_hexdigits($newg,$prev_ndig)}'
                 .'\n ${\lower_n_hexdigits($prev_got[$ri],$prev_ndig)}'
          unless lower_n_hexdigits($newg,$prev_ndig)
              eq lower_n_hexdigits($prev_got[$ri],$prev_ndig);
        $prev_got[$ri] = $newg;
      }
      $prev_ndig = $ndig;
    }
    note "1d: addrvis new ref #$ni = $new_got\n";
    last if $ndig >= 4;
  }
  addrvis_forget();
}

addrvis_digits(10);

note "dvisr(ref_to_unshared) = ",visnew->dvisr('$ref_to_unshared'), "\n";
note "dvisr(ref_to_shared) = ",visnew->dvisr('$ref_to_shared'), "\n";
note "addrvis(ref_to_unshared) = ",u(addrvis($ref_to_unshared)), "\n";
note "addrvis(ref_to_shared) = ",u(addrvis($ref_to_shared)), "\n";
note "addrvis(shared_cloned_var) = ",u(addrvis($shared_cloned_var)), "\n";
note "addrvis(href) = ",u(addrvis($href)), "\n";

{ my $str = visnew->Refaddr(1)->ivis('$ref_to_unshared'); # "\<dec:hex>111"
  my $str2 = visnew->ivisr('$ref_to_unshared');
  is($str, $str2, "'r' suffix implies Refaddr");
  my ($got) = ($str =~ /^(.*)\\111$/) or oops dvis '$str';
  ok(test_addrvis_result($got, 10, refaddr($ref_to_unshared), undef), "ref_to_unshared/10");
}
{ my $str = visnew->Refaddr(1)->ivis('$ref_to_shared'); # "\<S*dec:hex>222"
  my $str2 = visnew->ivisr('$ref_to_shared');
  is($str, $str2, "'r' suffix implies Refaddr (shared item)");
  my ($got) = ($str =~ /^(.*)\\222$/) or oops dvis '$str';
  ok(test_addrvis_result($got, 10, refaddr($ref_to_shared), is_shared($ref_to_shared)), "ref_to_shared/10");
}
{ my $str = visnew->Refaddr(1)->ivis('$shared_cloned_var'); # "\<S*dec:hex>{ zort => ... }"
  my ($got) = ($str =~ /^(.*)\{.*\}$/) or oops dvis '$str';
  ok(test_addrvis_result($got, 10, refaddr($shared_cloned_var), is_shared($shared_cloned_var)), "shared_cloned_var/10");
}

done_testing();

exit 0;
