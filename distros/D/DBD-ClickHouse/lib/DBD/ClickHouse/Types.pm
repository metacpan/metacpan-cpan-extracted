package DBD::ClickHouse::Types;

use 5.016;
use strict;
use warnings;

use B ();
use Config ();
use DBI ();

our $VERSION = '0.13';

# Digit strings this long always fit in a signed native integer, so the
# hot path can numify them without the overflow checks in integer_perl.
my $FAST_INT_DIGITS = (($Config::Config{ivsize} || 4) >= 8) ? 18 : 9;

my %SQL;
sub _sql {
    my ($name) = @_;
    return $SQL{$name} if exists $SQL{$name};
    my $cv = DBI->can($name)
        or die "DBI does not provide $name";
    return $SQL{$name} = $cv->();
}

sub sql_varchar   { _sql('SQL_VARCHAR') }
sub sql_char      { _sql('SQL_CHAR') }
sub sql_integer   { _sql('SQL_INTEGER') }
sub sql_smallint  { _sql('SQL_SMALLINT') }
sub sql_tinyint   { _sql('SQL_TINYINT') }
sub sql_bigint    { _sql('SQL_BIGINT') }
sub sql_real      { _sql('SQL_REAL') }
sub sql_double    { _sql('SQL_DOUBLE') }
sub sql_float     { _sql('SQL_FLOAT') }
sub sql_decimal   { _sql('SQL_DECIMAL') }
sub sql_numeric   { _sql('SQL_NUMERIC') }
sub sql_date      { _sql('SQL_DATE') }
sub sql_timestamp { _sql('SQL_TIMESTAMP') }
sub sql_boolean   { _sql('SQL_BOOLEAN') }
sub sql_bit       { _sql('SQL_BIT') }
sub sql_guid      { _sql('SQL_GUID') }
sub sql_array     { _sql('SQL_ARRAY') }
sub sql_unknown   { _sql('SQL_UNKNOWN_TYPE') }
sub sql_wvarchar  { _sql('SQL_WVARCHAR') }
sub sql_type_date { _sql('SQL_TYPE_DATE') }
sub sql_type_ts   { _sql('SQL_TYPE_TIMESTAMP') }

# -------------------------------------------------------------------------
# ClickHouse type grammar
# -------------------------------------------------------------------------

sub valid_type {
    my ($s) = @_;
    return 0 if !defined $s || $s eq '';
    return 0 if $s =~ /--|\/\*|\*\/|;|\\|`/;
    my $i = 0;
    return 0 unless _parse_type_at($s, \$i);
    _skip_ws($s, \$i);
    return $i == length $s;
}

sub assert_type {
    my ($s) = @_;
    die "invalid ClickHouse type name\n" unless valid_type($s);
    return $s;
}

sub _skip_ws {
    my ($s, $i) = @_;
    $$i++ while $$i < length($s) && substr($s, $$i, 1) =~ /\s/;
}

sub _parse_type_at {
    my ($s, $i) = @_;
    return 0 if $$i >= length $s;
    my $rest = substr($s, $$i);
    return 0 unless $rest =~ /\A([A-Za-z_][A-Za-z0-9_]*)/;
    $$i += length $1;
    return 1 if $$i >= length($s) || substr($s, $$i, 1) ne '(';
    $$i++; # (
    _skip_ws($s, $i);
    if ($$i < length($s) && substr($s, $$i, 1) eq ')') {
        $$i++;
        return 1;
    }
    while (1) {
        return 0 unless _parse_arg_at($s, $i);
        _skip_ws($s, $i);
        return 0 if $$i >= length $s;
        my $c = substr($s, $$i, 1);
        if ($c eq ',') { $$i++; _skip_ws($s, $i); next; }
        if ($c eq ')') { $$i++; return 1; }
        return 0;
    }
}

sub _parse_arg_at {
    my ($s, $i) = @_;
    _skip_ws($s, $i);
    return 0 if $$i >= length $s;
    my $c = substr($s, $$i, 1);
    if ($c eq "'") {
        return 0 unless _parse_quoted_at($s, $i);
        _optional_equals($s, $i);
        return 1;
    }
    if ($c =~ /[0-9+\-]/) {
        my $rest = substr($s, $$i);
        return 0 unless $rest =~ /\A[+\-]?\d+(?:\.\d+)?(?:[eE][+\-]?\d+)?/;
        $$i += length $&;
        return 1;
    }
    if ($c =~ /[A-Za-z_]/) {
        return 0 unless _parse_type_at($s, $i);
        _skip_ws($s, $i);
        if ($$i < length($s) && substr($s, $$i) =~ /\A[A-Za-z_]/) {
            # Nested(name Type, ...) — the first ident was a field name.
            return 0 unless _parse_type_at($s, $i);
        }
        _optional_equals($s, $i);
        return 1;
    }
    return 0;
}

sub _optional_equals {
    my ($s, $i) = @_;
    my $mark = $$i;
    _skip_ws($s, $i);
    return if $$i >= length($s) || substr($s, $$i, 1) ne '=';
    $$i++;
    _skip_ws($s, $i);
    return if $$i >= length $s;
    my $c = substr($s, $$i, 1);
    if ($c eq "'") {
        _parse_quoted_at($s, $i) or $$i = $mark;
        return;
    }
    my $rest = substr($s, $$i);
    if ($rest =~ /\A[+\-]?\d+(?:\.\d+)?/) {
        $$i += length $&;
        return;
    }
    $$i = $mark;
}

sub _parse_quoted_at {
    my ($s, $i) = @_;
    return 0 unless substr($s, $$i, 1) eq "'";
    $$i++;
    while ($$i < length $s) {
        my $c = substr($s, $$i, 1);
        if ($c eq '\\') { $$i += 2; next; }
        if ($c eq "'") {
            if ($$i + 1 < length($s) && substr($s, $$i + 1, 1) eq "'") {
                $$i += 2;
                next;
            }
            $$i++;
            return 1;
        }
        $$i++;
    }
    return 0;
}

sub split_type_args {
    my ($s) = @_;
    my @out;
    my $cur = '';
    my $depth = 0;
    my $quote = '';
    my $len = length $s;
    for (my $i = 0; $i < $len; $i++) {
        my $ch = substr($s, $i, 1);
        if ($quote) {
            $cur .= $ch;
            if ($ch eq '\\' && $i + 1 < $len) {
                $cur .= substr($s, ++$i, 1);
                next;
            }
            $quote = '' if $ch eq $quote;
            next;
        }
        if ($ch eq "'" || $ch eq '"') { $quote = $ch; $cur .= $ch; next; }
        if ($ch eq '(') { $depth++; $cur .= $ch; next; }
        if ($ch eq ')') { $depth--; $cur .= $ch; next; }
        if ($ch eq ',' && $depth == 0) {
            $cur =~ s/\A\s+|\s+\z//g;
            push @out, $cur;
            $cur = '';
            next;
        }
        $cur .= $ch;
    }
    $cur =~ s/\A\s+|\s+\z//g;
    push @out, $cur if $cur ne '' || @out;
    return \@out;
}

sub parse_type {
    my ($s) = @_;
    $s = '' if !defined $s;
    $s =~ s/\A\s+|\s+\z//g;
    my $full = $s;
    my $nullable = 0;
    my $low = 0;
    my $guard = 0;
    while ($guard++ < 8) {
        if ($s =~ /\ANullable\((.*)\)\z/s) {
            $nullable = 1;
            $s = $1;
            next;
        }
        if ($s =~ /\ALowCardinality\((.*)\)\z/s) {
            $low = 1;
            $s = $1;
            next;
        }
        last;
    }
    my ($base, $argstr);
    if ($s =~ /\A([A-Za-z_][A-Za-z0-9_]*)\((.*)\)\z/s) {
        ($base, $argstr) = ($1, $2);
    }
    elsif ($s =~ /\A([A-Za-z_][A-Za-z0-9_]*)\z/) {
        $base = $1;
    }
    else {
        $base = $s eq '' ? 'Unknown' : $s;
    }
    my $args = defined $argstr ? split_type_args($argstr) : [];
    my $info = {
        full             => $full,
        base             => $base,
        nullable         => $nullable ? 1 : 0,
        low_cardinality  => $low ? 1 : 0,
        args             => $args,
    };
    if ($base eq 'Array' && @$args == 1) {
        $info->{element} = parse_type($args->[0]);
    }
    elsif ($base eq 'Map' && @$args >= 2) {
        $info->{key_type}   = parse_type($args->[0]);
        $info->{value_type} = parse_type($args->[1]);
    }
    elsif ($base eq 'Tuple' && @$args) {
        $info->{tuple_types} = [ map { parse_type(_tuple_field_type($_)) } @$args ];
    }
    return $info;
}

# Tuple elements are types. Nested-style "name Type" is reduced to the type.
sub _tuple_field_type {
    my ($arg) = @_;
    if ($arg =~ /\A[A-Za-z_][A-Za-z0-9_]*\s+(.+)\z/s && valid_type($1)) {
        return $1;
    }
    return $arg;
}

sub is_numeric_base {
    my ($base) = @_;
    return 0 if !defined $base;
    return 1 if $base =~ /\A(?:U?Int\d+|Float\d+|Decimal\d*|Bool)\z/;
    return 0;
}

sub is_integer_base {
    my ($base) = @_;
    return $base && $base =~ /\AU?Int\d+\z/;
}

sub is_unsigned_base {
    my ($base) = @_;
    return $base && $base =~ /\AUInt\d+\z/;
}

sub is_float_base {
    my ($base) = @_;
    return $base && $base =~ /\AFloat\d+\z/;
}

sub is_decimal_base {
    my ($base) = @_;
    return $base && $base =~ /\ADecimal/;
}

sub is_stringish_base {
    my ($base) = @_;
    return 1 if !defined $base;
    return 0 if is_numeric_base($base);
    return 0 if $base =~ /\A(?:Date|DateTime|DateTime64|Array|Map|Tuple|Nested)\z/;
    return 1;
}

sub is_complex_base {
    my ($base) = @_;
    return $base && $base =~ /\A(?:Array|Map|Tuple|Nested|Variant|Dynamic|JSON|Object)\z/;
}

sub _decimal_prec_scale {
    my ($info) = @_;
    my $base = $info->{base};
    my $args = $info->{args};
    if ($base eq 'Decimal' && @$args >= 2) {
        return ($args->[0] + 0, $args->[1] + 0);
    }
    if ($base =~ /\ADecimal(32|64|128|256)\z/ && @$args) {
        my %max = (32 => 9, 64 => 18, 128 => 38, 256 => 76);
        return ($max{$1}, $args->[0] + 0);
    }
    if ($base eq 'Decimal' && @$args == 1) {
        return (undef, $args->[0] + 0);
    }
    return (undef, undef);
}

sub type_meta {
    my ($type) = @_;
    my $info = ref $type eq 'HASH' ? $type : parse_type($type);
    my $base = $info->{base};
    my ($prec, $scale) = (undef, undef);
    my $code = sql_varchar();
    my $is_num = 0;
    my $unsigned = 0;
    my $complex = is_complex_base($base) ? 1 : 0;

    if ($base eq 'Bool') {
        $code = sql_boolean();
        $is_num = 1;
        $prec = 1;
        $scale = 0;
    }
    elsif ($base =~ /\AInt(8|16|32|64|128|256)\z/) {
        my $bits = $1;
        $is_num = 1;
        $scale = 0;
        $prec = { 8 => 3, 16 => 5, 32 => 10, 64 => 19, 128 => 39, 256 => 77 }->{$bits};
        $code = $bits <= 8  ? sql_tinyint()
              : $bits <= 16 ? sql_smallint()
              : $bits <= 32 ? sql_integer()
              : $bits <= 64 ? sql_bigint()
              :               sql_numeric();
    }
    elsif ($base =~ /\AUInt(8|16|32|64|128|256)\z/) {
        my $bits = $1;
        $is_num = 1;
        $unsigned = 1;
        $scale = 0;
        $prec = { 8 => 3, 16 => 5, 32 => 10, 64 => 20, 128 => 39, 256 => 78 }->{$bits};
        $code = $bits <= 8  ? sql_tinyint()
              : $bits <= 16 ? sql_smallint()
              : $bits <= 32 ? sql_integer()
              : $bits <= 64 ? sql_bigint()
              :               sql_numeric();
    }
    elsif ($base eq 'Float32') {
        $code = sql_real();
        $is_num = 1;
        $prec = 7;
    }
    elsif ($base eq 'Float64') {
        $code = sql_double();
        $is_num = 1;
        $prec = 17;
    }
    elsif (is_decimal_base($base)) {
        $code = sql_decimal();
        $is_num = 1;
        ($prec, $scale) = _decimal_prec_scale($info);
    }
    elsif ($base eq 'Date' || $base eq 'Date32') {
        $code = sql_date();
        $prec = 10;
        $scale = 0;
    }
    elsif ($base eq 'DateTime') {
        $code = sql_timestamp();
        $prec = 19;
        $scale = 0;
    }
    elsif ($base eq 'DateTime64') {
        $code = sql_timestamp();
        my $p = (defined $info->{args}[0] && $info->{args}[0] =~ /\A\d+\z/)
            ? $info->{args}[0] + 0 : 3;
        $scale = $p;
        $prec = 20 + $p; # 'YYYY-MM-DD HH:MM:SS.' + fraction
    }
    elsif ($base eq 'FixedString') {
        $code = sql_char();
        $prec = ($info->{args}[0] =~ /\A\d+\z/) ? $info->{args}[0] + 0 : undef;
    }
    elsif ($base eq 'UUID') {
        $code = sql_guid();
        $prec = 36;
    }
    elsif ($base eq 'Array') {
        $code = sql_array();
    }
    elsif ($base =~ /\AEnum/) {
        $code = sql_varchar();
        my $longest = 0;
        for my $a (@{ $info->{args} }) {
            if ($a =~ /\A'((?:[^'\\]|\\.)*)'/) {
                my $label = $1;
                $longest = length($label) if length($label) > $longest;
            }
        }
        $prec = $longest || undef;
    }
    elsif ($base eq 'IPv4') { $prec = 15; }
    elsif ($base eq 'IPv6') { $prec = 45; }
    elsif ($base eq 'Nothing') { $code = sql_unknown(); }

    $info->{fast} = _fast_kind($base) if !defined $info->{fast};

    return {
        info       => $info,
        type_code  => $code,
        type_name  => $info->{full},
        precision  => $prec,
        scale      => $scale,
        nullable   => $info->{nullable} ? 1 : 0,
        is_num     => $is_num,
        unsigned   => $unsigned,
        complex    => $complex,
    };
}

# -------------------------------------------------------------------------
# Perl scalar classification
# -------------------------------------------------------------------------

sub _flags {
    my ($v) = @_;
    my $sv = B::svref_2object(\$v);
    return $sv->FLAGS;
}

sub is_boolean_ref {
    my ($v) = @_;
    return ref($v) && ref($v) =~ /Boolean\z/;
}

sub is_plain_string {
    my ($v) = @_;
    return 0 if !defined $v || ref $v;
    my $f = _flags($v);
    return ($f & B::SVf_POK) && !($f & (B::SVf_IOK | B::SVf_NOK));
}

sub is_perl_number {
    my ($v) = @_;
    return 0 if !defined $v || ref $v;
    return 0 if is_boolean_ref($v);
    my $f = _flags($v);
    return ($f & (B::SVf_IOK | B::SVf_NOK)) ? 1 : 0;
}

# Return a Perl integer if $s fits in a native IV/UV, otherwise undef.
# Never numifies a value that would be rounded to an NV.
sub integer_perl {
    my ($s) = @_;
    return undef if !defined $s || $s !~ /\A-?(?:0|[1-9]\d*)\z/;
    my $neg = $s =~ /\A-/;
    my $digits = $s;
    $digits =~ s/\A-//;
    $digits =~ s/\A0+(?=\d)//;
    my $uv = $Config::Config{uvsize} || 4;
    my ($max_neg, $max_pos);
    if ($uv >= 8) {
        $max_neg = '9223372036854775808';
        $max_pos = '18446744073709551615';
    }
    else {
        $max_neg = '2147483648';
        $max_pos = '4294967295';
    }
    my $lim = $neg ? $max_neg : $max_pos;
    return undef if length($digits) > length($lim);
    return undef if length($digits) == length($lim) && $digits gt $lim;
    my $n = 0 + $s;
    my $f = _flags($n);
    return undef unless $f & B::SVf_IOK;
    return $n;
}

sub _float_special {
    my ($s) = @_;
    return undef if !defined $s || ref $s;
    return 1 * 'NaN'  if $s =~ /\A[+\-]?nan\z/i;
    return -1 * 'Inf' if $s =~ /\A-inf(?:inity)?\z/i;
    return 1 * 'Inf'  if $s =~ /\A[+\-]?inf(?:inity)?\z/i;
    return undef;
}

sub _snap_f32 {
    my ($n) = @_;
    return unpack('f', pack('f', $n));
}

sub format_decimal {
    my ($s, $scale) = @_;
    return $s if !defined $s;
    $s = "$s" if ref $s;
    return $s if !defined $scale || $scale !~ /\A\d+\z/;
    return $s if $s !~ /\A([+\-]?)(\d+)(?:\.(\d+))?\z/;
    my ($sign, $int, $frac) = ($1, $2, $3 // '');
    $sign = '' if $sign eq '+';
    if (length($frac) < $scale) {
        $frac .= '0' x ($scale - length($frac));
    }
    elsif (length($frac) > $scale) {
        return $s;
    }
    return $scale ? "$sign$int.$frac" : "$sign$int";
}

# -------------------------------------------------------------------------
# Result coercion
# -------------------------------------------------------------------------

# Empty string means "use the full decoder" (arrays, decimals, FixedString).
sub _fast_kind {
    my ($base) = @_;
    return '' if !defined $base;
    return 'i32'  if $base =~ /\A(?:Int|UInt)(?:8|16|32)\z/;
    return 'int'  if $base =~ /\AU?Int(?:64|128|256)\z/;
    return 'f32'  if $base eq 'Float32';
    return 'f64'  if $base eq 'Float64';
    return 'bool' if $base eq 'Bool';
    return 'date' if $base eq 'Date' || $base eq 'Date32' || $base eq 'DateTime' || $base eq 'DateTime64';
    return 'str'  if $base eq 'String' || $base =~ /\AEnum/ || $base eq 'UUID'
        || $base eq 'IPv4' || $base eq 'IPv6';
    return '';
}

sub _fast_bool {
    my ($v) = @_;
    if (ref $v) {
        return $$v ? 1 : 0 if ref($v) =~ /Boolean\z/;
        return $v ? 1 : 0;
    }
    if ($v =~ /\A(?:true|false|0|1)\z/i) {
        return (lc($v) eq 'true' || $v eq '1') ? 1 : 0;
    }
    return $v ? 1 : 0;
}

sub _fast_wide_int {
    my ($v) = @_;
    if (ref $v) {
        return $$v ? 1 : 0 if ref($v) =~ /Boolean\z/;
        return "$v";
    }
    my $s = "$v";
    if ($s =~ /\A-?(?:0|[1-9]\d*)\z/) {
        my $digits = length($s);
        $digits-- if substr($s, 0, 1) eq '-';
        return 0 + $s if $digits <= $FAST_INT_DIGITS;
    }
    my $as = integer_perl($s);
    return defined $as ? $as : $s;
}

# Straight-line row decoder for the common scalar shapes. A Perl for-loop
# with a kind check per cell is several times slower than this, and large
# selects are dominated by that loop. The generated source only contains
# our own kind names and column indexes, never SQL text.
#
# Non-nullable numbers skip the undef/ref tests. ClickHouse JSON does not
# emit null for those columns, and the branch is visible at a few hundred
# thousand rows. Nullable columns keep the test. $max, when passed, is the
# statement's clickhouse_max_length array; string and date widths are
# updated here so the caller does not walk the row again.
sub _row_program {
    my ($infos, $opt) = @_;
    return undef if !$infos || !@$infos;
    return undef if ref($infos->[0]) ne 'HASH';
    return undef if ($opt->{nested} || 'perl') ne 'perl';
    return undef if $opt->{chop_blanks};
    my $cached = $infos->[0]{_rowcode};
    return $cached if ref $cached;
    return undef if defined $cached; # 0 means "not compilable"
    my (@kinds, @nulls);
    for my $info (@$infos) {
        return $infos->[0]{_rowcode} = 0 if ref($info) ne 'HASH';
        my $k = $info->{fast};
        $k = $info->{fast} = _fast_kind($info->{base}) if !defined $k;
        return $infos->[0]{_rowcode} = 0
            if $k ne 'str' && $k ne 'date' && $k ne 'i32' && $k ne 'f32' && $k ne 'f64'
            && $k ne 'int' && $k ne 'bool';
        push @kinds, $k;
        push @nulls, $info->{nullable} ? 1 : 0;
    }
    # One sub walks the whole batch. A Perl sub call per row costs more
    # than the conversions inside it.
    my @src = (
        'sub {',
        'my ($rows, $max) = @_;',
        'my $n = @$rows;',
        'my @out;',
        'for (my $r = 0; $r < $n; $r++) {',
        'my $v = $rows->[$r];',
        'my @o;',
    );
    my @len_i;
    my $i = 0;
    while ($i <= $#kinds) {
        my $k = $kinds[$i];
        my $null = $nulls[$i];
        if ($k eq 'str' || $k eq 'date') {
            push @src, "\$o[$i] = \$v->[$i];";
            push @len_i, $i;
            $i++;
            next;
        }
        if ($k eq 'f32' && !$null) {
            # One pack/unpack for a run of Float32 columns. Four separate
            # pack calls were a visible share of a wide numeric scan.
            my $j = $i + 1;
            $j++ while $j <= $#kinds && $kinds[$j] eq 'f32' && !$nulls[$j];
            my $len = $j - $i;
            if ($len == 1) {
                push @src, "\$o[$i] = unpack('f', pack('f', 0 + \$v->[$i]));";
            }
            else {
                my $tmpl = 'f' . $len;
                my $lhs = join ', ', map { "\$o[$_]" } $i .. $j - 1;
                my $rhs = join ', ', map { "0 + \$v->[$_]" } $i .. $j - 1;
                push @src, "($lhs) = unpack('$tmpl', pack('$tmpl', $rhs));";
            }
            $i = $j;
            next;
        }
        if ($k eq 'int') {
            # 0.10: 64-bit and wider integers. Short digit strings numify
            # directly; anything longer goes through the overflow checks.
            # 0.02 left this kind out, which sent every row of a result
            # with a UInt64 column down the per-cell path (about 3x slower).
            push @src, "my \$a$i = \$v->[$i]; \$o[$i] = !defined(\$a$i) ? undef : (!ref(\$a$i) && length(\$a$i) <= $FAST_INT_DIGITS) ? 0 + \$a$i : _fast_wide_int(\$a$i);";
            $i++;
            next;
        }
        if ($k eq 'bool') {
            push @src, "my \$a$i = \$v->[$i]; \$o[$i] = defined(\$a$i) ? _fast_bool(\$a$i) : undef;";
            $i++;
            next;
        }
        if ($k eq 'f32') {
            push @src, "my \$a$i = \$v->[$i]; \$o[$i] = defined(\$a$i) ? unpack('f', pack('f', 0 + \$a$i)) : undef;";
        }
        elsif ($null) {
            push @src, "my \$a$i = \$v->[$i]; \$o[$i] = defined(\$a$i) ? 0 + \$a$i : undef;";
        }
        else {
            push @src, "\$o[$i] = 0 + \$v->[$i];";
        }
        $i++;
    }
    if (@len_i) {
        push @src, 'if ($max) {';
        for my $i (@len_i) {
            if ($nulls[$i]) {
                push @src, "if (defined \$o[$i] && !ref \$o[$i]) { my \$n$i = length \$o[$i]; \$max->[$i] = \$n$i if \$n$i > \$max->[$i] }";
            }
            else {
                push @src, "my \$n$i = length \$o[$i]; \$max->[$i] = \$n$i if \$n$i > \$max->[$i];";
            }
        }
        push @src, '}';
    }
    push @src, '$out[$r] = \@o;', '}', 'return \@out;', '}';
    my $code = eval join "\n", @src;
    if (!$code) {
        warn "DBD::ClickHouse: row decoder failed to compile: $@";
        return $infos->[0]{_rowcode} = 0;
    }
    return $infos->[0]{_rowcode} = $code;
}

# $list is an array of decoded JSON rows. Returns an array of coerced rows.
sub coerce_rows {
    my ($list, $infos, $opt, $max) = @_;
    $opt ||= {};
    $list ||= [];
    return [] if !@$list;
    if (my $code = _row_program($infos, $opt)) {
        $infos->[0]{_row_ran} = 1 if $infos && ref($infos->[0]) eq 'HASH';
        return $code->($list, $max);
    }
    my @out;
    push @out, coerce_row($_, $infos, $opt, $max) for @$list;
    return \@out;
}

sub coerce_row {
    my ($vals, $infos, $opt, $max) = @_;
    $opt ||= {};
    if (my $code = _row_program($infos, $opt)) {
        $infos->[0]{_row_ran} = 1;
        return $code->([$vals], $max)->[0];
    }
    $infos->[0]{_row_ran} = 0 if $infos && ref($infos->[0]) eq 'HASH';
    my $perl = ($opt->{nested} || 'perl') eq 'perl';
    my $chop = $opt->{chop_blanks} ? 1 : 0;
    my @out;
    my $last = $#$vals;
    for (my $i = 0; $i <= $last; $i++) {
        my $v = $vals->[$i];
        if (!defined $v) {
            $out[$i] = undef;
            next;
        }
        my $info = $infos->[$i];
        my $kind = '';
        if (ref($info) eq 'HASH') {
            $kind = $info->{fast};
            $kind = $info->{fast} = _fast_kind($info->{base}) if !defined $kind;
        }
        if (!$perl || $kind eq '') {
            $out[$i] = _coerce_full($v, $info, $opt);
            next;
        }
        if ($kind eq 'str' || $kind eq 'date') {
            if (ref $v) {
                $out[$i] = _coerce_full($v, $info, $opt);
            }
            elsif ($chop && $kind eq 'str') {
                my $c = $v;
                $c =~ s/[ ]+\z//;
                $out[$i] = $c;
            }
            else {
                $out[$i] = $v;
            }
        }
        elsif ($kind eq 'i32') {
            if (ref $v) {
                $out[$i] = ref($v) =~ /Boolean\z/ ? ($$v ? 1 : 0) : "$v";
            }
            else {
                $out[$i] = 0 + $v;
            }
        }
        elsif ($kind eq 'f32' || $kind eq 'f64') {
            if (ref $v) {
                $out[$i] = ref($v) =~ /Boolean\z/ ? ($$v ? 1 : 0) : "$v";
            }
            else {
                my $n = 0 + $v;
                $out[$i] = $kind eq 'f32' ? unpack('f', pack('f', $n)) : $n;
            }
        }
        elsif ($kind eq 'int') {
            $out[$i] = _fast_wide_int($v);
        }
        elsif ($kind eq 'bool') {
            $out[$i] = _fast_bool($v);
        }
        else {
            $out[$i] = _coerce_full($v, $info, $opt);
        }
    }
    return \@out;
}

sub coerce {
    my ($value, $type, $opt) = @_;
    $opt ||= {};
    return undef if !defined $value;
    my $info = ref($type) eq 'HASH' ? $type : parse_type($type // 'String');
    $info->{fast} = _fast_kind($info->{base}) if !defined $info->{fast};
    if (($opt->{nested} || 'perl') eq 'perl' && $info->{fast} ne '') {
        return coerce_row([$value], [$info], $opt)->[0];
    }
    return _coerce_full($value, $info, $opt);
}

sub _coerce_full {
    my ($value, $type, $opt) = @_;
    $opt ||= {};
    return undef if !defined $value;
    my $info = ref($type) eq 'HASH' ? $type : parse_type($type // 'String');
    my $base = $info->{base};
    my $nested = $opt->{nested} || 'perl';

    if (is_boolean_ref($value) && !is_complex_base($base)) {
        $value = $$value ? 1 : 0;
    }

    my $out;
    if ($base eq 'Bool') {
        if (!ref $value && $value =~ /\A(?:true|false|0|1)\z/i) {
            $out = (lc($value) eq 'true' || $value eq '1') ? 1 : 0;
        }
        else {
            $out = $value ? 1 : 0;
        }
    }
    elsif (is_integer_base($base)) {
        if (ref $value) {
            $out = "$value";
        }
        elsif (is_perl_number($value) && "$value" !~ /[eE.]/) {
            my $as = integer_perl("$value");
            $out = defined $as ? $as : "$value";
        }
        else {
            my $as = integer_perl("$value");
            $out = defined $as ? $as : "$value";
        }
    }
    elsif ($base eq 'Float32' || $base eq 'Float64') {
        my $special = _float_special($value);
        if (defined $special) {
            $out = $special;
        }
        elsif (ref $value) {
            $out = "$value";
        }
        else {
            my $n = 0 + $value;
            $out = $base eq 'Float32' ? _snap_f32($n) : $n;
        }
    }
    elsif (is_decimal_base($base)) {
        my (undef, $scale) = _decimal_prec_scale($info);
        $out = format_decimal("$value", $scale);
    }
    elsif ($base eq 'FixedString') {
        $out = "$value";
        $out =~ s/\x00+\z// unless $opt->{keep_fixed_padding};
        $out =~ s/[ ]+\z// if $opt->{chop_blanks};
    }
    elsif ($base eq 'Array') {
        if (ref $value eq 'ARRAY') {
            my $elem = $info->{element} || parse_type('String');
            $out = [ map { coerce($_, $elem, $opt) } @$value ];
        }
        else {
            $out = "$value";
        }
    }
    elsif ($base eq 'Map') {
        if (ref $value eq 'HASH') {
            my $kt = $info->{key_type}   || parse_type('String');
            my $vt = $info->{value_type} || parse_type('String');
            my %h;
            for my $k (keys %$value) {
                my $ck = coerce($k, $kt, $opt);
                $h{ defined $ck ? "$ck" : '' } = coerce($value->{$k}, $vt, $opt);
            }
            $out = \%h;
        }
        else {
            $out = "$value";
        }
    }
    elsif ($base eq 'Tuple') {
        if (ref $value eq 'ARRAY') {
            my $types = $info->{tuple_types} || [];
            my @t;
            for my $i (0 .. $#$value) {
                my $t = $types->[$i] || parse_type('String');
                push @t, coerce($value->[$i], $t, $opt);
            }
            $out = \@t;
        }
        elsif (ref $value eq 'HASH') {
            $out = $value;
        }
        else {
            $out = "$value";
        }
    }
    elsif ($base eq 'Date' || $base eq 'Date32' || $base eq 'DateTime' || $base eq 'DateTime64') {
        $out = "$value";
    }
    elsif ($base eq 'Nothing') {
        $out = undef;
    }
    else {
        # String, Enum, UUID, IP, JSON scalars, unknown.
        if (ref $value eq 'ARRAY' || ref $value eq 'HASH') {
            $out = $value;
        }
        else {
            $out = "$value";
            $out =~ s/[ ]+\z// if $opt->{chop_blanks} && ($base eq 'String' || $base =~ /\AEnum/);
        }
    }

    if ($nested ne 'perl' && ref $out && is_complex_base($base)) {
        if ($nested eq 'json') {
            return json_text($out);
        }
        if ($nested eq 'text') {
            return sql_literal($out);
        }
    }
    return $out;
}

# -------------------------------------------------------------------------
# SQL literals (client-side binding and quote)
# -------------------------------------------------------------------------

sub sql_string {
    my ($s) = @_;
    $s = '' if !defined $s;
    $s = "$s" if ref $s;
    $s =~ s/\\/\\\\/g;
    $s =~ s/'/\\'/g;
    $s =~ s/\x00/\\0/g;
    $s =~ s/\n/\\n/g;
    $s =~ s/\r/\\r/g;
    $s =~ s/\t/\\t/g;
    $s =~ s/([\x01-\x08\x0B\x0C\x0E-\x1F])/sprintf('\\x%02X', ord($1))/ge;
    return "'$s'";
}

sub _number_token {
    my ($v) = @_;
    return 'NULL' if !defined $v;
    my $special = _float_special($v);
    if (defined $special) {
        return 'nan'  if $special != $special;
        return $special < 0 ? '-inf' : 'inf';
    }
    my $s = "$v";
    if ($s =~ /\A[+\-]?nan\z/i) { return 'nan'; }
    if ($s =~ /\A[+\-]?inf(?:inity)?\z/i) {
        return $s =~ /\A-/ ? '-inf' : 'inf';
    }
    if ($s =~ /\A[+\-]?(?:(?:0|[1-9]\d*)(?:\.\d+)?|\.\d+)(?:[eE][+\-]?\d+)?\z/) {
        $s =~ s/\A\+//;
        return $s;
    }
    die "value is not a numeric literal: $s\n";
}

sub _kind_from_sql_type {
    my ($sql_type) = @_;
    return undef if !defined $sql_type || ref $sql_type;
    my %kind;
    $kind{ sql_tinyint() }   = 'int';
    $kind{ sql_smallint() }  = 'int';
    $kind{ sql_integer() }   = 'int';
    $kind{ sql_bigint() }    = 'int';
    $kind{ sql_float() }     = 'float';
    $kind{ sql_real() }      = 'float';
    $kind{ sql_double() }    = 'float';
    $kind{ sql_decimal() }   = 'decimal';
    $kind{ sql_numeric() }   = 'decimal';
    $kind{ sql_bit() }       = 'bool';
    $kind{ sql_boolean() }   = 'bool';
    $kind{ sql_date() }      = 'date';
    $kind{ sql_timestamp() } = 'date';
    $kind{ sql_type_date() } = 'date';
    $kind{ sql_type_ts() }   = 'date';
    $kind{ sql_char() }      = 'string';
    $kind{ sql_varchar() }   = 'string';
    $kind{ sql_wvarchar() }  = 'string';
    $kind{ sql_guid() }      = 'string';
    return $kind{$sql_type};
}

sub sql_literal {
    my ($value, $type) = @_;
    return 'NULL' if !defined $value;

    my $ch_type;
    my $sql_type;
    if (ref $type eq 'HASH') {
        $ch_type  = $type->{clickhouse_type};
        $sql_type = $type->{TYPE};
    }
    elsif (defined $type && $type =~ /\A-?\d+\z/) {
        $sql_type = $type + 0;
    }
    elsif (defined $type && length $type) {
        $ch_type = $type;
    }

    if (defined $ch_type) {
        assert_type($ch_type);
        return _literal_for_ch_type($value, parse_type($ch_type), $ch_type);
    }
    if (is_boolean_ref($value)) {
        return $$value ? 'true' : 'false';
    }
    if (ref $value eq 'ARRAY') {
        return _array_literal($value, undef);
    }
    if (ref $value eq 'HASH') {
        return _map_literal($value, undef);
    }
    if (ref $value) {
        $value = "$value";
    }

    my $kind = _kind_from_sql_type($sql_type);
    if ($kind && $kind =~ /\A(?:int|float|decimal)\z/) {
        return _number_token($value);
    }
    if ($kind && $kind eq 'bool') {
        return $value ? 'true' : 'false';
    }
    if ($kind && $kind eq 'date') {
        return sql_string($value);
    }
    if ($kind && $kind eq 'string') {
        return sql_string($value);
    }
    if (is_perl_number($value)) {
        return _number_token($value);
    }
    return sql_string($value);
}

sub _literal_for_ch_type {
    my ($value, $info, $full) = @_;
    return 'NULL' if !defined $value;
    my $base = $info->{base};
    if (ref $value eq 'ARRAY' && $base eq 'Array') {
        return _array_literal($value, $full);
    }
    if (ref $value eq 'ARRAY' && $base eq 'Tuple') {
        my $inner = join(', ', map { sql_literal($_) } @$value);
        return "CAST(($inner) AS $full)";
    }
    if (ref $value eq 'HASH' && ($base eq 'Map' || $base eq 'JSON' || $base eq 'Object')) {
        return _map_literal($value, $full);
    }
    if (is_boolean_ref($value) || $base eq 'Bool') {
        my $b = is_boolean_ref($value) ? ($$value ? 1 : 0) : ($value ? 1 : 0);
        return $b ? 'true' : 'false';
    }
    if (is_numeric_base($base)) {
        return _number_token($value);
    }
    return sql_string(ref $value ? "$value" : $value);
}

sub _array_literal {
    my ($value, $full_type) = @_;
    my $inner = join(', ', map { sql_literal($_) } @$value);
    my $lit = "[$inner]";
    if (defined $full_type) {
        assert_type($full_type) unless valid_type($full_type);
        return "CAST($lit AS $full_type)";
    }
    if (!@$value) {
        return 'CAST([] AS Array(String))';
    }
    return $lit;
}

sub _map_literal {
    my ($value, $full_type) = @_;
    my @pairs;
    for my $k (sort keys %$value) {
        push @pairs, sql_literal("$k") . ', ' . sql_literal($value->{$k});
    }
    my $lit = 'map(' . join(', ', @pairs) . ')';
    if (defined $full_type) {
        assert_type($full_type);
        return "CAST($lit AS $full_type)";
    }
    return $lit;
}

# Query-parameter encoding (ClickHouse "escaped" text, not SQL quotes).
sub param_text {
    my ($value, $ch_type) = @_;
    return '\\N' if !defined $value;
    if (ref $value eq 'ARRAY' || ref $value eq 'HASH' || is_boolean_ref($value)) {
        my $lit = sql_literal($value, $ch_type);
        return $lit;
    }
    if (defined $ch_type && valid_type($ch_type)) {
        my $info = parse_type($ch_type);
        if (is_numeric_base($info->{base}) || $info->{base} eq 'Bool') {
            my $lit = _literal_for_ch_type($value, $info, $ch_type);
            return $lit;
        }
    }
    elsif (is_perl_number($value)) {
        return _number_token($value);
    }
    my $s = ref $value ? "$value" : $value;
    $s =~ s/\\/\\\\/g;
    $s =~ s/\n/\\n/g;
    $s =~ s/\r/\\r/g;
    $s =~ s/\t/\\t/g;
    $s =~ s/\x00/\\0/g;
    return $s;
}

sub infer_ch_type {
    my ($value) = @_;
    return 'Nullable(String)' if !defined $value;
    if (is_boolean_ref($value)) {
        return 'Bool';
    }
    if (ref $value eq 'ARRAY') {
        return 'Array(String)' if !@$value;
        my $all_int = 1;
        for my $el (@$value) {
            $all_int = 0 if !defined $el || ref $el || !is_perl_number($el) || "$el" =~ /[eE.]/;
        }
        return $all_int ? 'Array(Int64)' : 'Array(String)';
    }
    if (ref $value eq 'HASH') {
        return 'Map(String, String)';
    }
    if (ref $value) {
        return 'String';
    }
    if (is_perl_number($value)) {
        my $f = _flags($value);
        if (($f & B::SVf_IOK) && !($f & B::SVf_NOK)) {
            if (($f & B::SVf_IVisUV) && "$value" !~ /\A-/) {
                return 'UInt64';
            }
            return 'Int64';
        }
        return 'Float64';
    }
    return 'String';
}

# -------------------------------------------------------------------------
# JSON encoding for JSONEachRow inserts. Returns a Unicode Perl string
# (not a byte string). The HTTP layer UTF-8-encodes the request body.
# -------------------------------------------------------------------------

sub json_text {
    my ($v) = @_;
    return 'null' if !defined $v;
    if (is_boolean_ref($v)) {
        return $$v ? 'true' : 'false';
    }
    if (ref $v eq 'ARRAY') {
        return '[' . join(',', map { json_text($_) } @$v) . ']';
    }
    if (ref $v eq 'HASH') {
        my @p;
        for my $k (sort keys %$v) {
            push @p, _json_string($k) . ':' . json_text($v->{$k});
        }
        return '{' . join(',', @p) . '}';
    }
    if (ref $v) {
        return _json_string("$v");
    }
    my $special = _float_special($v);
    if (defined $special) {
        return '"nan"'  if $special != $special;
        return $special < 0 ? '"-inf"' : '"inf"';
    }
    if (is_perl_number($v)) {
        my $f = _flags($v);
        if (($f & B::SVf_IOK) && !($f & B::SVf_NOK)) {
            return "$v";
        }
        my $s = sprintf('%.17g', $v);
        return $s;
    }
    # Digit strings that do not fit in a native integer stay quoted so the
    # text is preserved. ClickHouse casts numeric JSON strings.
    return _json_string($v);
}

sub json_row {
    my ($columns, $row, $types) = @_;
    my @parts;
    for my $i (0 .. $#$columns) {
        my $val = $row->[$i];
        my $enc;
        if (defined $types && defined $types->[$i] && valid_type($types->[$i])) {
            $enc = _json_typed($val, parse_type($types->[$i]));
        }
        else {
            $enc = json_text($val);
        }
        push @parts, _json_string($columns->[$i]) . ':' . $enc;
    }
    return '{' . join(',', @parts) . '}';
}

sub _json_typed {
    my ($val, $info) = @_;
    return 'null' if !defined $val;
    my $base = $info->{base};
    if ($base eq 'Array' && ref $val eq 'ARRAY') {
        my $elem = $info->{element};
        return '[' . join(',', map {
            $elem ? _json_typed($_, $elem) : json_text($_)
        } @$val) . ']';
    }
    if ($base eq 'Map' && ref $val eq 'HASH') {
        my $vt = $info->{value_type};
        my @p;
        for my $k (sort keys %$val) {
            my $ev = $vt ? _json_typed($val->{$k}, $vt) : json_text($val->{$k});
            push @p, _json_string($k) . ':' . $ev;
        }
        return '{' . join(',', @p) . '}';
    }
    if ($base eq 'Tuple' && ref $val eq 'ARRAY') {
        my $types = $info->{tuple_types} || [];
        my @p;
        for my $i (0 .. $#$val) {
            push @p, $types->[$i]
                ? _json_typed($val->[$i], $types->[$i])
                : json_text($val->[$i]);
        }
        return '[' . join(',', @p) . ']';
    }
    if ($base eq 'Bool' || is_boolean_ref($val)) {
        my $b = is_boolean_ref($val) ? $$val : $val;
        return $b ? 'true' : 'false';
    }
    if (is_integer_base($base) || is_decimal_base($base)) {
        my $s = "$val";
        if ($s =~ /\A[+\-]?(?:0|[1-9]\d*)(?:\.\d+)?\z/) {
            $s =~ s/\A\+//;
            return $s;
        }
        return _json_string($s);
    }
    if (is_float_base($base) && is_perl_number($val)) {
        return json_text($val);
    }
    return _json_string(ref $val ? "$val" : $val);
}

sub _json_string {
    my ($s) = @_;
    $s = '' if !defined $s;
    $s = "$s" if ref $s;
    $s =~ s/\\/\\\\/g;
    $s =~ s/"/\\"/g;
    $s =~ s/\x08/\\b/g;
    $s =~ s/\x0C/\\f/g;
    $s =~ s/\n/\\n/g;
    $s =~ s/\r/\\r/g;
    $s =~ s/\t/\\t/g;
    $s =~ s/([\x00-\x07\x0B\x0E-\x1F])/sprintf('\\u%04X', ord($1))/ge;
    return '"' . $s . '"';
}

# -------------------------------------------------------------------------
# SQLSTATE
# -------------------------------------------------------------------------

my %SQLSTATE = (
    16  => '42S22', # NO_SUCH_COLUMN_IN_TABLE
    36  => '22023', # BAD_ARGUMENTS
    43  => '07006', # ILLEGAL_TYPE_OF_ARGUMENT
    47  => '42S22', # UNKNOWN_IDENTIFIER
    48  => '0A000', # NOT_IMPLEMENTED
    53  => '22000', # TYPE_MISMATCH
    60  => '42S02', # UNKNOWN_TABLE
    62  => '42000', # SYNTAX_ERROR
    69  => '22003', # ARGUMENT_OUT_OF_BOUND
    81  => '3D000', # UNKNOWN_DATABASE
    159 => 'HYT00', # TIMEOUT_EXCEEDED
    164 => '25006', # READONLY
    192 => '28000', # UNKNOWN_USER
    193 => '28000', # WRONG_PASSWORD
    194 => '28000', # AUTHENTICATION_FAILED
    202 => '53300', # TOO_MANY_SIMULTANEOUS_QUERIES
    209 => 'HYT00', # SOCKET_TIMEOUT
    210 => '08S01', # NETWORK_ERROR
    241 => '53200', # MEMORY_LIMIT_EXCEEDED
    394 => '57014', # QUERY_WAS_CANCELLED
    396 => '2201W', # TOO_MANY_ROWS
    516 => '28000', # AUTHENTICATION_FAILED (older builds)
);

sub sqlstate_for {
    my ($code) = @_;
    return 'HY000' if !defined $code;
    return $SQLSTATE{$code} if exists $SQLSTATE{$code};
    return 'HY000';
}

1;

__END__

=head1 NAME

DBD::ClickHouse::Types - ClickHouse type parsing, literals, and coercion

=head1 DESCRIPTION

Internal helpers for L<DBD::ClickHouse>. The routines here turn ClickHouse
type names into DBI metadata, render safe SQL literals, and coerce decoded
JSON values into Perl scalars.

=cut
