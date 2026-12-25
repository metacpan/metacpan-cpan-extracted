package PerCUDA::Data;
use v5.40;
use Carp ();
use Exporter 'import';
use Scalar::Util qw(blessed looks_like_number);
use List::Util   ();
use B            ();

our @EXPORT_OK =
    qw(float32 driver_ndarray shape zeros copy_array convert_array scalar_value check_value element_problem is_ndarray ndarray_has_type
    type_code type_name removed_option check_ndarray store_ndarray int_ndarray pdl_type);

# Errors point at the caller of the public method, not at the helpers.
our @CARP_NOT = qw(PerCUDA PerCUDA::Engine PerCUDA::Engine::GPU PerCUDA::Engine::Perl PerCUDA::Array);

# Options that no longer exist, with what to do instead; every entry point
# (new, :GPU options, context, configure) reports them the same way.
my %REMOVED_OPTION = (
    dim       => "dim is not an option; the kernel's my (\$x, ...) = thread_index() gives the dimensions",
    retval    => 'retval is now called returns',
    perl_jobs => 'perl_jobs is now called perl_processes',
);

# The error message for a removed option, or undef.
sub removed_option ($key) { return $REMOVED_OPTION{$key} }

# PDL type of each PerCUDA type. PDL itself is never loaded here: an ndarray
# can only arrive when the caller has loaded it.
my %PDL_TYPE = (i => 'long', f => 'float', d => 'double');

# Type names: int, float and double, or i, f and d for short. Internally
# PerCUDA uses the short codes.
my %TYPE_CODE = (int => 'i',   float => 'f',     double => 'd', i => 'i', f => 'f', d => 'd');
my %TYPE_NAME = (i   => 'int', f     => 'float', d => 'double');

# The code (i, f or d) of a type name, or undef if it is not one.
sub type_code ($name) { return defined $name && !ref $name ? $TYPE_CODE{$name} : undef }

# The name (int, float or double) of a type code.
sub type_name ($code) { return $TYPE_NAME{$code} // $code }

sub is_ndarray ($value) { return blessed $value && $value->isa('PDL') }

# Whether an ndarray holds the PerCUDA type $type (long, float or double).
sub ndarray_has_type ($ndarray, $type) { return $ndarray->type eq $PDL_TYPE{$type} }

# The PDL type name of a PerCUDA type code.
sub pdl_type ($type) { return $PDL_TYPE{$type} }

# Dimensions of a rectangular nested array, following the first element down
# to $rank levels, outermost first. For a PDL ndarray this is the reverse of
# ->dims (PDL lists the innermost dimension first; the memory order is the same).
sub shape ($ref, $rank) {
    if (is_ndarray($ref)) {
        my @dims = reverse $ref->dims;
        Carp::croak("PerCUDA: ndarray must have at least $rank dimensions, not " . scalar(@dims))
            if @dims < $rank;
        return [ @dims[ 0 .. $rank - 1 ] ];
    }
    my @dims;
    my $node = $ref;
    for my $level (1 .. $rank) {
        Carp::croak("PerCUDA: expected a $rank-dimensional array reference")
            unless ref $node eq 'ARRAY';
        push @dims, scalar @$node;
        $node = $node->[0];
    }
    return \@dims;
}

sub zeros ($dims) {
    return [ (0) x $dims->[0] ] if @$dims == 1;
    my @inner = @{$dims}[ 1 .. $#$dims ];
    return [ map { zeros(\@inner) } 1 .. $dims->[0] ];
}

sub copy_array ($ref, $rank) {
    return [@$ref] if $rank == 1;
    return [ map { copy_array($_, $rank - 1) } @$ref ];
}

# DriverAPI's element type names, as they appear in its error messages.
my %DRIVER_TYPE = (i => 'i32', f => 'f32', d => 'f64');
my ($INT_MIN, $INT_MAX) = (-2147483648, 2147483647);

# Why $value cannot be stored as $type (i, f or d), in the words of
# CUDA::DriverAPI, or undef if it can. undef is not a problem (it counts as
# 0). Floats take any number; an int takes a number whose fraction, if any,
# is cut toward zero and that then fits in 32 bits. Nothing here warns.
sub element_problem ($type, $value) {
    return undef unless defined $value;    ## no critic (ProhibitExplicitReturnUndef)
    return 'not a number' if ref $value || !looks_like_number($value);
    return undef          if $type ne 'i';    ## no critic (ProhibitExplicitReturnUndef)
    my $number = 0 + $value;
    return 'not an integer' if $number != $number || $number == 9**9**9 || $number == -9**9**9;
    $number = int $number;
    return "outside $INT_MIN..$INT_MAX" if $number < $INT_MIN || $number > $INT_MAX;
    return undef;    ## no critic (ProhibitExplicitReturnUndef)
}

# One argument as the GPU stores it: undef is 0, an int has its fraction cut
# toward zero, and a value that is not a number, or an int that does not fit
# in 32 bits, croaks (the message of CUDA::DriverAPI's fill and kernel
# arguments).
sub scalar_value ($type, $value) {
    check_value($type, $value);
    no warnings 'uninitialized';
    return $type eq 'i' ? unpack('l', pack 'l', int $value) : 0 + $value;
}

# Croaks if $value cannot be stored as $type (see element_problem); returns
# $value itself (so that a fill value keeps the sign of -0.0).
sub check_value ($type, $value) {
    if (my $problem = element_problem($type, $value)) {
        Carp::croak("Invalid $DRIVER_TYPE{$type} value: $value ($problem)");
    }
    return $value;
}

# The elements of a row as int32 (see element_problem). pack 'l*' does it
# all in one step for plain data, which is recognised by packing the result
# back as doubles and getting the input's bytes (a fraction, a wrapped value
# or -0.0 differ; text dies on the fatal numeric warning, inf and nan in
# pack). The rest is looked at one element at a time, dying with the message
# of CUDA::DriverAPI's write_array for the first element that does not fit.
# $path is the position of the row, like "[2]".
sub _int_row ($row, $path) {
    my @int = eval {
        no warnings qw(uninitialized numeric);
        use warnings FATAL => 'numeric';
        my @i = unpack 'l*', pack 'l*', @$row;
        (pack 'd*', @i) eq (pack 'd*', @$row) ? @i : ();
    };
    return \@int if @int == @$row;

    # Fractions (or -0.0): as doubles, the row is fine if every one lies in
    # (INT_MIN - 1, INT_MAX + 1) and none is nan (then the sum is not), and
    # pack 'l*' cuts the fractions toward zero. Not for text, inf or the rest.
    my @d = eval {
        no warnings qw(uninitialized numeric);
        use warnings FATAL => 'numeric';
        unpack 'd*', pack 'd*', @$row;
    };
    if (@d == @$row) {
        my ($max, $min, $sum) = (List::Util::max(@d), List::Util::min(@d), List::Util::sum0(@d));
        return [ unpack 'l*', pack 'l*', @d ] if $max < $INT_MAX + 1 && $min > $INT_MIN - 1 && $sum == $sum;
    }
    _check_row($row, 'i', $path);
    no warnings 'uninitialized';
    return [ unpack 'l*', pack 'l*', map { int } @$row ];    # (an IV, also for -0.5)
}

# Dies with DriverAPI's message for the first element of a row that is not a
# number (or, for an int, does not fit).
sub _check_row ($row, $type, $path) {
    for my $k (0 .. $#$row) {
        my $problem = element_problem($type, $row->[$k]) // next;
        die "Invalid $DRIVER_TYPE{$type} element $path\[$k]: $row->[$k] ($problem)\n";
    }
    return;
}

# Copy of a nested array with every element converted the way the GPU stores
# it: as int32 for i (a fraction cut toward zero, a value that does not fit
# an error), rounded to single precision for f, as a double for d; undef is 0
# and text that is not a number an error, with the messages of
# CUDA::DriverAPI's write_array.
# The shape is checked in the same pass, with the messages of
# CUDA::DriverAPI's write_array (which the GPU engine reports): the first path
# down the array gives the size of each level; a row of another size,
# something that is not an array reference where a row is expected and a
# reference in place of a number are errors. Dies with the message, without
# a location.
sub convert_array ($ref, $rank, $type) {
    die "Expected an array reference\n" unless ref $ref eq 'ARRAY';
    return _convert($ref, 1, $rank, $type, [], '');
}

sub _convert ($node, $level, $rank, $type, $size, $path) {
    if ($level == $rank) {
        if (grep { ref } @$node) {
            my ($k) = grep { ref $node->[$_] } 0 .. $#$node;
            die "Element $path\[$k] is a reference, not a number\n";
        }
        return _int_row($node, $path) if $type eq 'i';
        my $row = eval {
            no warnings qw(uninitialized numeric);
            use warnings FATAL => 'numeric';    # text that is not a number
            $type eq 'f' ? _floats($node) : [ unpack 'd*', pack 'd*', @$node ];
        };

        # (the fatal warning is lexical: _floats turns it on for itself)
        return $row if $row;
        _check_row($node, $type, $path);
        die $@;
    }
    my @rows;
    for my $k (0 .. $#$node) {
        my $row = $node->[$k];
        die "Element $path\[$k] is not an array reference\n" unless ref $row eq 'ARRAY';
        $size->[$level] //= @$row;
        die "Row $path\[$k] has " . @$row . " elements, expected $size->[$level]\n" if @$row != $size->[$level];
        push @rows, _convert($row, $level + 1, $rank, $type, $size, "$path\[$k]");
    }
    return \@rows;
}

# The elements of a row rounded to single precision as CUDA::DriverAPI stores
# them. pack 'f' goes through a double, which rounds an integer beyond 2**53
# twice (and may end on the wrong float); the driver converts integers
# directly, so those are rounded here in one step. Only the elements of
# magnitude 2**24 or more can differ, so the common row costs one extra pass
# of List::Util::max and min over the floats.
sub _floats ($row) {
    no warnings qw(uninitialized numeric);
    use warnings FATAL => 'numeric';    # dies on text; the caller names the element
    my @f = unpack 'f*', pack 'f*', @$row;
    my ($max, $min) = (List::Util::max(@f), List::Util::min(@f));
    return \@f unless !($max < 16777216 && $min > -16777216);    # also when a nan hides the others
    for my $k (0 .. $#f) {
        next unless !($f[$k] < 16777216 && $f[$k] > -16777216) && $f[$k] == $f[$k];
        $f[$k] = _direct_float($row->[$k]) // next;
    }
    return \@f;
}

# One value as float32 does for a scalar kernel argument: the same rounding,
# for a single value.
sub float32 ($value) {
    no warnings qw(uninitialized numeric);
    my $f = unpack 'f', pack 'f', $value;
    return $f if $f < 16777216 && $f > -16777216 || $f != $f;
    return _direct_float($value) // $f;
}

# The float nearest to an integer held as an integer (an IV or UV that is not
# also a double, or a string of digits, as sv_to_float of CUDA::DriverAPI
# decides), rounded to nearest even in one step; undef for any other value.
sub _direct_float ($value) {
    return if ref $value;
    my $flags = B::svref_2object(\$value)->FLAGS;
    my ($negative, $magnitude);
    if ($flags & B::SVf_POK) {
        return
            unless $value =~ /\A\s*([+-]?)0*([0-9]+)\s*\z/
            && (length $2 < 20 || length $2 == 20 && $2 le '18446744073709551615');
        ($negative, $magnitude) = ($1 eq '-', $2 + 0);
    }
    elsif ($flags & B::SVf_IOK && !($flags & B::SVf_NOK)) {
        $negative  = !($flags & B::SVf_IVisUV) && $value < 0;
        $magnitude = $negative ? ~$value + 1 : $value;
    }
    else {
        return;
    }
    my $bits = length sprintf '%b', $magnitude;
    if ($bits > 24) {
        my $shift = $bits - 24;
        my $kept  = $magnitude >> $shift;
        my $rest  = $magnitude & ((1 << $shift) - 1);
        my $half  = 1 << ($shift - 1);
        $kept++ if $rest > $half || $rest == $half && $kept & 1;
        $magnitude = $kept * 2**$shift;    # at most 24 significant bits: exact
    }
    my $f = unpack 'f', pack 'f', $magnitude;
    return $negative ? -$f : $f;
}

# PDL bad values are not supported: the GPU would take the raw bad value and
# the perl engine a 0, so an ndarray that holds any is refused.
sub check_ndarray ($ndarray, $what) {
    Carp::croak("PerCUDA: $what holds PDL bad values, which are not supported (replace them first)")
        if $ndarray->badflag && $ndarray->nbad;
    return;
}

# The ndarray as CUDA::DriverAPI can copy it: the types it has no element type
# for (long double, half) are converted to double first, which is also what
# the perl engine sees (unpdl gives doubles), and a copy then goes through the
# usual conversion to the type of the array. The caller's ndarray is not
# changed. Other ndarrays are returned as they are.
sub driver_ndarray ($ndarray) {
    return $ndarray unless "@{[ $ndarray->type ]}" =~ /\A(?:ldouble|half)\z/;
    return $ndarray->convert(PDL::Type->new('double'));
}

# The ndarray as a long one, converted by PDL itself (the C cast of its
# convert) unless it is one already; PerCUDA does not look at the values.
sub int_ndarray ($ndarray) {
    return $ndarray if $ndarray->type eq 'long';
    return $ndarray->convert(PDL::Type->new('long'));
}

# Stores a nested array of dims $dims (outermost first) into the caller's
# ndarray, converting to its type. The ndarray is only reshaped when it does
# not have the dims (an empty one): reshaping a view (a slice, a transposed
# ndarray) would detach it from its parent, and the results would be lost.
sub store_ndarray ($ndarray, $nested, $dims) {
    $ndarray->reshape(reverse @$dims) if join(',', reverse $ndarray->dims) ne join(',', @$dims);
    $ndarray .= PDL->pdl($ndarray->type, $nested);
    return $ndarray;
}

1;
