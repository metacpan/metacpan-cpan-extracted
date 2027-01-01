# License: Public Domain or CC0
# See https://creativecommons.org/publicdomain/zero/1.0/

#
# Shared test utilities and peeking interfaces for Data::Dumper::Interp
#
package t_DDITestUtil;

use t_Common qw/oops/;  # strict, warnings, Data::Dumper::Interp, ...

require Exporter;
use parent 'Exporter';
our @EXPORT = qw/test_addrvis test_addrvis_result parse_addrvis_result
                 get_addrvis_ndigits set_addrvis_ndigits
                 get_addrvis_seen get_addrvis_dec_abbrs
                 get_addrvis_HEX_FIRST
                 get_addrvis_NDIG_USES_HEX
                 get_addrvis_USING_THREADS_SHARED

                 getPkgVar verifConfig setPkgVar callPkgNew
                /;
our @EXPORT_OK = qw/$pkgname/;

BEGIN{
  # Directly re-export the DDI functions so if they are constants
  # dead code can be removed from tests.
  *get_addrvis_HEX_FIRST = *Data::Dumper::Interp::_ADDRVIS_HEX_FIRST;
  *get_addrvis_NDIG_USES_HEX = *Data::Dumper::Interp::_ADDRVIS_NDIG_USES_HEX;
  *get_addrvis_USING_THREADS_SHARED = *Data::Dumper::Interp::_USING_THREADS_SHARED;
};

use Data::Dumper::Interp;
sub get_addrvis_ndigits()     { $Data::Dumper::Interp::addrvis_ndigits // oops}
sub set_addrvis_ndigits($)    { $Data::Dumper::Interp::addrvis_ndigits = $_[0]; }
sub get_addrvis_seen()        { $Data::Dumper::Interp::addrvis_seen // oops}
sub get_addrvis_dec_abbrs()   { $Data::Dumper::Interp::addrvis_dec_abbrs // oops}
#sub get_addrvis_HEX_FIRST()   { Data::Dumper::Interp::_ADDRVIS_HEX_FIRST() // oops}
#sub get_addrvis_NDIG_USES_HEX()   { Data::Dumper::Interp::_ADDRVIS_NDIG_USES_HEX() // oops}

our $pkgname = "Data::Dumper::Interp";

sub parse_addrvis_result($) {
  my $input = shift;
  # RETURNS ($type, $decimalpart, $hexpart,$sid_dec, $sid_hex)

  # We don't care where a shared-object marker is as long as it is within the <...>
  $input =~ /\A(.*?)\<(.*)>\z/ or oops "mal-formed addrvis result: ",vis($input);
  my ($type, $rest) = ($1, $2);
  # Currently the order is dec:hex
  $rest =~ qr/^ ([\da-fA-F]+):([\da-fA-F]+) (?: \[S:([\da-fA-F]+):([\da-fA-F]+)\] )? $/x
    or oops "mal-formed addrvis value: ",dvis('$input $rest');
  my ($dec, $hex, $shared_dec, $shared_hex) =
                 get_addrvis_HEX_FIRST ? ($2, $1, $4, $3) : ($1, $2, $3, $4);

  return($type, $dec, $hex, $shared_dec, $shared_hex);
}

sub test_addrvis_result($$$$) {
  my ($got, $exp_ndigits, $value, $shared_id) = @_;
  # If $value is undef, accept any value
oops unless $exp_ndigits < 20 && $value =~ /^\d+$/ && ($shared_id//0) =~ /^\d+$/;
  my ($decchars, $hexchars) =
    defined($value)
      ? (substr($value, -$exp_ndigits), substr(sprintf("%x",$value), -$exp_ndigits))
      : (qr/\d+/, qr/[a-f0-9]+/i)
    ;
  my $max_lz = $exp_ndigits - 1;

  my ($type, $dec, $hex, $shared_dec, $shared_hex) = parse_addrvis_result($got);

  if (defined $shared_id) {
    croak "Expecting shared-data-id in addrvis result ", vis($got)
      unless defined $shared_dec;
  } else {
    croak "UNEXPECTED shared-data-id in addrvis result ", vis($got)
      if defined $shared_dec;
  }

  if ($dec !~ /\A0{0,$max_lz}$decchars\z/ ||  $hex !~ /\A0{0,$max_lz}$hexchars\z/) {
    croak "Wrong addrvis(${\u($value)}) result ${\vis($got)} : expecting dec=$decchars hex=$hexchars  (got $dec $hex)\n",
      dvis('   $got   $exp_ndigits\n'),
      "       value=",sprintf("%d=0x%x\n", $value, $value),
      "   shared_id=",(defined($shared_id) ? sprintf("%d=0x%x", $shared_id, $shared_id) : "undef"),
      "\n";
  }
  if (length($dec) > $exp_ndigits) {
    croak "decimal part exceeds $exp_ndigits digits in addrvis result ${\vis($got)}\n";
  }
  if (length($hex) > $exp_ndigits) {
    croak "hex part ${\vis($hex)} exceeds $exp_ndigits digits in addrvis result ${\vis($got)}\n";
  }
  if (wantarray) {
    # Return parsed components to facilitate further checks
    return ($type, $dec, $hex, $shared_dec, $shared_hex);
  }
  return 1;  # e.g. so can do "ok(test(...))";
}

sub test_addrvis($$$;$) {
  my ($arg, $exp_ndigits, $exp_value, $exp_shared_id) = @_;
  my $got = Data::Dumper::Interp::addrvis($arg);
  test_addrvis_result($got, $exp_ndigits, $exp_value, $exp_shared_id)
}


sub getPkgVar($) {
  my ($varname) = @_;
  no strict 'refs'; my $r = eval "\$${pkgname}::$varname"; die $@ if $@;
  $r
}
sub verifConfig($;$) {
  my ($varname, $exp_val) = @_;
  # Check that the global Config variable and default object setting agree;
  # If an expected value was given, check that it is the value.
  my $r_var = getPkgVar($varname);
  my $r_obj = visnew->$varname();
  croak "\$${pkgname}::$varname=",u($r_var)," but visnew->$varname() returned ", u($r_obj)
    unless u($r_var) eq u($r_obj);
  if (@_ > 1) {
    croak "\$${pkgname}::$varname=",u($r_var)," but ",u($exp_val)," was expected"
      unless u($r_var) eq u($exp_val);
  }
  $r_var
}
sub setPkgVar($$) {
  my ($varname, $value) = @_;
  no strict 'refs'; eval "\$${pkgname}::$varname = \$value"; die $@ if $@;
}
sub callPkgNew(@) {
  no strict 'refs'; my $r; eval "\$r = ${pkgname}->new(\@_)"; die $@ if $@;
  $r
}

1;
