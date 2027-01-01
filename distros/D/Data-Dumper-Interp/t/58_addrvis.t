#!/usr/bin/env perl
use FindBin qw($Bin);
use lib $Bin;
use t_Common qw/oops/; # strict, warnings, Carp, etc.
use t_TestCommon ':silent', # Test2::V0 etc.
                  qw/bug displaystr timed_run
                     mycheckeq_literal mycheck @quotes
                     $debug/;

use t_DDITestUtil qw/test_addrvis
                     get_addrvis_ndigits get_addrvis_seen get_addrvis_dec_abbrs
                     get_addrvis_HEX_FIRST get_addrvis_NDIG_USES_HEX/;

use Scalar::Util qw(refaddr weaken);
use List::Util qw(shuffle);
use Math::BigInt;

use Data::Dumper::Interp qw/:all alvis addrvis_digits addrvis_forget/;
$Data::Dumper::Interp::Foldwidth = 0;  # no folding

my $addrvis_re = qr/[A-Za-z][:\w]*\<\d+:[\da-fA-F]+\>/;

# How is addrvis() implemented today?
my $hexordec = get_addrvis_NDIG_USES_HEX ? "hex" : "dec";  # maxdigits applies to...
sub fmtra($) { get_addrvis_NDIG_USES_HEX ? sprintf("0x%x",$_[0]) : $_[0] }

##################################################
# Check addrvis() auto-increasing number of digits
##################################################

{
  my ($ndigits, @addresses);
  sub check_addresses() {
    for my $value (@addresses) {
      test_addrvis($value, $ndigits, $value); # (arg, exp_ndigits, exp_value)
    }
  }

  sub maxoff($) {
    my $ndigits = shift;
    my $base = get_addrvis_NDIG_USES_HEX ? 16 : 10;
    ($base ** $ndigits) - 1;
  }

  Data::Dumper::Interp::addrvis_forget();
  $ndigits = 3;

  my $first = 0x42000;
  #my $first = 0;
  my $last = $first + maxoff($ndigits);
  my @starting_addresses = shuffle($first..$last);
  @addresses = (@starting_addresses, shuffle($first..($first+16)));

  check_addresses();
  ok(1, "addrvis stays with 3 $hexordec digits for ".fmtra($first)."..".fmtra($last));

  $ndigits = 4;
  my $next = $first+maxoff(3)+1;
  for my $a ($next..($next+99)) {
    $next = $a;
    unshift @addresses, $a;
    check_addresses();
  }
  $next = $first+maxoff(4);
  unshift @addresses, $next;
  check_addresses();
  ok(1, "addrvis advanced to 4 $hexordec digits correctly for ".fmtra($first)."..".fmtra($next));

  $ndigits = 6;
  unshift @addresses, $first+maxoff(5)+1, $first+maxoff(6);
  check_addresses();
  for my $n (1..50) {
    unshift @addresses, $first+maxoff(5)+$n;
    check_addresses();
  }
  unshift @addresses, $first+maxoff(6);
  check_addresses();
  ok(1, "addrvis jumped to 6 digits correctly");

  Data::Dumper::Interp::addrvis_forget();
  @addresses = @starting_addresses;
  $ndigits = 3;
  check_addresses();
  ok(1, "addrvis_forget()");

  addrvis_digits(10);
  $ndigits = 10;
  check_addresses();
  ok(1, "addrvis_digits()");
}

##################################################

my $aref = [100,101,102];
my $weak_aref = $aref; weaken($weak_aref);
my $href = {aaa => 100};
my $sref = \42;
my $bigint = Math::BigInt->new("1234567890987654321234567890987654321");
my $complicated = [ 42, $aref, $aref, $href, $href, $sref, $sref, $bigint ];

sub refaddress_part($) { addrvis(refaddr $_[0]) }
my $aref_ra;
my $href_ra;
my $sref_ra;
my $bigint_ra;
my $complicated_ra;

my $saved_ndigits = 0;
sub reget_addrvis() {
  # Pre-run in case number of digits needs to increase from before or mid-way
  () = (visnew->Objects(0)->rvis($bigint));
  foreach ($aref, $href, $sref, $bigint, $complicated) { () = (addrvis) }
  my $nd = get_addrvis_ndigits();

  $aref_ra   = refaddress_part $aref;
  $href_ra   = refaddress_part $href;
  $sref_ra   = refaddress_part $sref;
  $bigint_ra = refaddress_part $bigint;
  $complicated_ra = refaddress_part $complicated;
  oops unless $nd == get_addrvis_ndigits();

  if ($nd != $saved_ndigits) {
    note "[line ".(caller(0))[2]."] addrvis_ndigits is now $nd" if $debug;
    $saved_ndigits = $nd;
    return 1 # Return true if ndigits changed
  } else {
    note "[line ".(caller(0))[2]."] addrvis_ndigits is unchanged" if $debug;
    return 0
  }
}
reget_addrvis;

my $aref_vis  = vis($aref);
my $href_vis  = vis($href);
my $sref_vis  = vis($sref);
my $bigint_vis= vis($bigint);

if ($debug) {
  note "aref_vis=$aref_vis";
  note "href_vis=$href_vis";
  note "sref_vis=$sref_vis";
  note "bigint_vis=$bigint_vis";

  note "rvis('foo')=",rvis('foo');
  note "rvis(42)=",rvis(42);
  note "rvis(\$href)=",rvis($href);
  note "rvis(\$aref)=",rvis($aref);
  note "rvis(\$sref)=",rvis($sref);
  note "rvis(\$bigint)=",rvis($bigint);
  note "visnew->Objects(0)->rvis(\$bigint)=",visnew->Objects(0)->rvis($bigint);
}

fail("Unexpected ndigits change") if reget_addrvis;

# Basic tests
{
  my ($decchars, $hexchars);
  if (Data::Dumper::Interp::_ADDRVIS_LZ_DEC) {
    $decchars = substr(sprintf("%020d",refaddr($aref)),-get_addrvis_ndigits());
  } else {
    $decchars = substr(sprintf("%d",refaddr($aref)),-get_addrvis_ndigits());
  }
  if (Data::Dumper::Interp::_ADDRVIS_LZ_HEX) {
    $hexchars = substr(sprintf("%020x",refaddr($aref)),-get_addrvis_ndigits());
  } else {
    $hexchars = substr(sprintf("%x",refaddr($aref)),-get_addrvis_ndigits());
  }
  # $aref and $weak_aref point to the same array, so should have the same hex/dec value
  is( addrvis($aref),  "ARRAY<${decchars}:${hexchars}>", "Basic addrvis(ref) \@Line ".__LINE__,
      dvis '${\get_addrvis_ndigits()} $aref' );
  is( addrvis($weak_aref),  "ARRAY<${decchars}:${hexchars}(W)>", "Basic addrvis(weak ref) \@Line ".__LINE__,
      dvis '${\get_addrvis_ndigits()} $aref' );

  is( addrvis(refaddr $aref),
      "<${decchars}:${hexchars}>", "Basic addrvis(number)".__LINE__,
      dvis '${\get_addrvis_ndigits()} $aref' );

  is( addrvisl($aref), "ARRAY ${decchars}:${hexchars}", "Basic addrvisl(ref) \@Line ".__LINE__,
      dvis '${\get_addrvis_ndigits()} $aref' );

  is( addrvisl(refaddr $aref),
      "${decchars}:${hexchars}", "Basic addrvisl(number) \@Line ".__LINE__,
      dvis '${\get_addrvis_ndigits()} $aref' );
}

#
### rvis, rvisq ###
#
sub check_rvis($) {
  my $item = shift;
  my $addr = refaddr($item);
  my $abbr_addr = addrvis($addr);
  my ($exp, $desc);
  my $vis_result = vis($item);
  my $visq_result = visq($item);
  if (defined $addr) {
    my $reftype = reftype($item);
    my $ref     = ref($item); # class name if blessed
    confess dvis 'mal-formed addrvis(refaddr) result $abbr_addr ($addr)'
      unless defined($abbr_addr)
             && $abbr_addr =~ /^\<\d{3,99}:[\da-f]{3,99}\>$/;
    $exp = $abbr_addr.$vis_result;
    $desc = sprintf "rvis(%s) is %s", u($item), rvis($exp);
  } else {
    # item is not a reference
    die "addrvis(undef) should be 'undef' not <<$abbr_addr>>"
      unless $abbr_addr eq "undef";
    $exp = $vis_result;
    $desc = sprintf "NON-ref: rvis(%s) eq vis eq %s", u($item), vis($exp);
    #FIXME: what about addrvis(non-ref) ??
  }
  $desc .= " [line ".(caller(0))[2]."]";
  my $rvis_result = rvis($item);
  is($rvis_result, $exp, $desc);
}
check_rvis($href);
check_rvis($aref);
check_rvis($sref);
check_rvis($bigint);
check_rvis(42);
check_rvis(undef);

fail("Unexpected ndigits change") if reget_addrvis;

{ my $s = rvisq({aaa => "hello"});
  like($s, qr/^<\d+:[\da-fA-F]+>\{aaa => 'hello'\}$/, "rvisq result is $s");
}

note "avisr(\@\$aref)=",avisr(@$aref) if $debug;
is (avisr(@$aref), "(100,101,102)", "avisr with non-ref ary elements");

for ([$aref,"ARRAY"], [$href,"HASH"], [$sref,"SCALAR"],
     [$bigint,"Math::BigInt"]) {
  my ($theref, $type) = @$_;

  my $plain = vis($theref);
  my $addrvis = addrvis($theref);
  my $abbr_addr = refaddress_part($theref);

  my $rvis_re = qr/\Q${abbr_addr}${plain}\E/a;

  my $subsequent_rvis_re =
         $type eq "ARRAY"  ? qr/\Q${abbr_addr}[...]\E/ :
         $type eq "HASH"   ? qr/\Q${abbr_addr}{...}\E/ :
         $type eq "SCALAR" ? qr/\Q${abbr_addr}\E\\\Q...\E/ :
                             qr/\Q$addrvis\E/;

  { my $got = avisr(42,$theref,44);
    my $exp_re = qr/^\(42,${rvis_re},44\)$/;
    like($got, $exp_re, "avisr with $type $plain [s,r,s]");
  }
  { my $got = visnew->avisr($theref, $theref, 44);
    my $exp_re = qr/^\(${rvis_re},${subsequent_rvis_re},44\)$/;
    like($got, $exp_re, "avisr with $type $plain [r,r,s]",
         dvis '$rvis_re $addrvis $abbr_addr');
  }
}

reget_addrvis;

#
### rivis, dvisr etc.
#
my $complicated_vis = vis($complicated);
note "complicated_vis=$complicated_vis" if $debug;

$Data::Dumper::Interp::Foldwidth = 0;
my $str = '$href $aref $sref $bigint\n$complicated';
my $dvis_normal = dvis $str;
note "normal dvis: $dvis_normal" if $debug;
fail("Unexpected ndigits change") if reget_addrvis;

my $dvis_r = dvisr $str;
note "r dvis: $dvis_r" if $debug;
fail("Unexpected ndigits change") if reget_addrvis;
like($dvis_r, qr/^\Qhref=${href_ra}${href_vis} aref=${aref_ra}${aref_vis} sref=${sref_ra}${sref_vis}\E\s+\Qbigint=${bigint_ra}${bigint_vis}\E\s+complicated=\Q${complicated_ra}[42,${aref_ra}${aref_vis},${aref_ra}[...]\E.*/, "dvisr test");

done_testing();

exit 0;
