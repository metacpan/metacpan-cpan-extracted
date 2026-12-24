package CUDA::DriverAPI::Memory;
use v5.40;
use Carp         ();
use Scalar::Util ();

our $VERSION = "v0.0.2";

# The methods shared by device buffers (CUDA::DriverAPI::Buffer) and
# page-locked host buffers (CUDA::DriverAPI::HostBuffer): byte and array
# access with bounds checks. A subclass provides the copies:
#
#   _put($bytes, $offset, $stream)        write a byte string
#   _get($offset, $size, $stream)         read a byte string
#   _get_into(\$bytes, $stream)           fill a byte string from the start
#   _array_put($array, $type, $rank, $stream)
#   _array_get($type, \@dims, $into, $stream)
#   _check_stream($stream)                croak if streams do not apply

my $MAX_EMPTY_ROWS = 65536;

# pack() formats of the array element types, in native byte order. Kernel
# arguments use the same types (plus ptr and bytes).
#<<< keep the pairs aligned
our %ELEMENT_FORMAT = (
    i8  => 'c', u8  => 'C',
    i16 => 's', u16 => 'S',
    i32 => 'l', u32 => 'L',
    i64 => 'q', u64 => 'Q',
    f32 => 'f', f64 => 'd',
);
#>>>

# The ranges of the integer types up to 32 bits; pack() would silently wrap
# values outside them. 64-bit types are only checked to be integers of the
# right sign, since Perl numbers cannot hold all of their values exactly.
#<<< keep the pairs aligned
my %INTEGER_RANGE = (
    i8  => [ -128, 127 ],                 u8  => [ 0, 255 ],
    i16 => [ -32768, 32767 ],             u16 => [ 0, 65535 ],
    i32 => [ -2147483648, 2147483647 ],   u32 => [ 0, 4294967295 ],
);
#>>>

# Why $value cannot be stored as $type, or undef if it can.
sub _element_problem ($type, $value) {
    return 'not a number' unless defined $value && !ref $value && Scalar::Util::looks_like_number($value);
    return if $type eq 'f32' || $type eq 'f64';
    return 'not an integer' unless $value =~ /\A\s*[-+]?[0-9]+\s*\z/ || ($value == int($value) && $value - $value == 0);
    return 'negative' if $type =~ /\Au/ && $value < 0;
    my $range = $INTEGER_RANGE{$type} or return;
    return "outside $range->[0]..$range->[1]" if $value < $range->[0] || $value > $range->[1];
    return;
}

our $INT_MAX = '2147483647';
our $U64_MAX = '18446744073709551615';

# Whether a string of decimal digits is at most $max (a decimal string).
# Compared as text, so that values beyond 2**53 keep every digit and values
# beyond the C type do not wrap or clamp when the XS converts them.
sub _digits_at_most ($digits, $max) {
    $digits =~ s/\A0+(?=[0-9])//;
    return length $digits < length $max || (length $digits == length $max && $digits le $max);
}

# One element of a numeric type, packed as the device stores it.
sub _pack_element ($type, $value) {
    my $format = defined $type ? $ELEMENT_FORMAT{$type} : undef;
    Carp::croak("Unknown element type: " . ($type // 'undef')) unless $format;
    if (my $problem = _element_problem($type, $value)) {
        Carp::croak("Invalid $type value: " . ($value // 'undef') . " ($problem)");
    }
    return $type eq q{f32} ? CUDA::DriverAPI::_pack_f32($value) : pack $format, $value;
}

# Runs an XS call whose argument errors are plain croaks, and reports them at
# the caller's line instead of inside this distribution.
sub _at_caller ($code) {
    my @result;
    my $ok = eval { @result = $code->(); 1 };
    return $result[0] if $ok;
    my $error = $@;
    die $error if ref $error;

    # The location is the last " at FILE line N." (the file name may contain spaces).
    $error =~ s/\A(.*) at [^\n]*? line \d+(?:, <[^>]*> (?:line|chunk) \d+)?\.\n\z/$1/s;
    Carp::croak($error);
}

sub ptr  ($self) { return $self->{ptr} }
sub size ($self) { return $self->{size} }

sub write ($self, $data, %args) {
    _check_keys(\%args, qw(offset stream));
    Carp::croak("No data to write") unless defined $data;
    $self->_check_stream($args{stream});
    my $offset = $args{offset} // 0;
    $self->_check_range($offset, _at_caller(sub { CUDA::DriverAPI::_byte_length($data) }));
    _at_caller(sub { $self->_put($data, $offset, $args{stream}) });
    return $self;
}

sub read ($self, %args) {
    _check_keys(\%args, qw(offset size stream));
    $self->_check_stream($args{stream});
    my $offset = $args{offset} // 0;
    my $size   = $args{size}   // ($offset =~ /\A[0-9]+\z/ && $offset < $self->{size} ? $self->{size} - $offset : 0);
    $self->_check_range($offset, $size);
    return _at_caller(sub { $self->_get($offset, $size, $args{stream}) });
}

sub write_array ($self, $array, %args) {
    _check_keys(\%args, qw(type rank stream));
    $self->_check_stream($args{stream});
    return _at_caller(sub { $self->_write_pdl($array, %args) }) if _is_pdl($array);

    my $type = $args{type} // Carp::croak("type is required");
    my $rank = $args{rank} // 1;
    Carp::croak("Invalid rank: $rank (expected 1 to 3)") unless $rank =~ /\A[1-3]\z/;
    _check_array_type($type);
    return _at_caller(sub { $self->_array_put($array, $type, $rank, $args{stream}) });
}

sub read_array ($self, %args) {
    _check_keys(\%args, qw(type dims into as stream));
    $self->_check_stream($args{stream});
    my $type = $args{type} // Carp::croak("type is required");
    my $dims = $args{dims} // Carp::croak("dims is required");
    my $as   = $args{as}   // (_is_pdl($args{into}) ? 'pdl' : 'array');
    Carp::croak("dims must be an array reference of 1 to 3 sizes")
        unless ref $dims eq 'ARRAY' && @$dims >= 1 && @$dims <= 3;
    for my $dim (@$dims) {
        Carp::croak("Invalid dimension: " . ($dim // 'undef')) unless defined $dim && $dim =~ /\A[0-9]+\z/;
    }
    Carp::croak("as must be 'array' or 'pdl'") unless $as eq 'array' || $as eq 'pdl';
    Carp::croak("into is an ndarray, which as => 'array' cannot fill") if $as eq 'array' && _is_pdl($args{into});

    return _at_caller(sub { $self->_read_pdl($type, $dims, $args{into}, $args{stream}) }) if $as eq 'pdl';

    # A nested array gets the rows before its first zero size even when it is
    # empty, which the size check does not bound. Allow as many rows as the
    # buffer has bytes (data that fits never has more), or 65536.
    my $rows = 1;
    for my $dim (@$dims) {
        if ($dim == 0) {
            my $limit = $self->{size} > $MAX_EMPTY_ROWS ? $self->{size} : $MAX_EMPTY_ROWS;
            Carp::croak("dims [@$dims] describe $rows empty rows, more than the limit of $limit") if $rows > $limit;
            last;
        }
        $rows *= $dim;
    }
    _check_array_type($type);
    return _at_caller(sub { $self->_array_get($type, $dims, $args{into}, $args{stream}) });
}

# The XS sees a C string, so "u8\0junk" would pass as u8 there.
sub _check_array_type ($type) {
    Carp::croak("Unknown array element type: $type") unless exists $ELEMENT_FORMAT{$type};
    return;
}

sub _check_keys ($args, @known) {
    my %known   = map       { $_ => 1 } @known;
    my @unknown = sort grep { !$known{$_} } keys %$args;
    Carp::croak("Unknown argument: @unknown") if @unknown;
    return;
}

sub _check_range ($self, $offset, $size) {
    for my $value ($offset, $size) {
        Carp::croak("Invalid offset or size: $value") unless $value =~ /\A[0-9]+\z/;
    }
    return if _sum_within($offset, $size, $self->{size});
    Carp::croak("Range $offset..@{[ _range_end($offset, $size) ]} is outside the buffer of $self->{size} bytes");
}

# $offset + $size, exact: below 2**53 a number, beyond (a wrapped buffer may
# be as large as 2**64 - 1 bytes) a Math::BigInt, as floating point sums
# would lose the last byte.
sub _range_end ($offset, $size) {
    return $offset + $size if length($offset) < 16 && length($size) < 16;
    require Math::BigInt;
    return Math::BigInt->new($offset)->badd($size);
}

# Whether $offset + $size <= $limit (decimal digit strings).
sub _sum_within ($offset, $size, $limit) {
    my $end = _range_end($offset, $size);
    return $end <= $limit unless ref $end || length($limit) >= 16;
    require Math::BigInt;
    return Math::BigInt->new("$end") <= Math::BigInt->new($limit);
}

# ---------------------------------------------------------------------------
# PDL support. PDL is optional: nothing here loads it unless the caller passes
# an ndarray or asks for one with `as => 'pdl'`. An ndarray stores its
# elements contiguously with dimension 0 varying fastest, which is exactly the
# row-major layout of write_array/read_array with the dimensions reversed, so
# the data is copied to and from the device without per-element conversion.
# ---------------------------------------------------------------------------

# Element types and the PDL type names that store them.
#<<< keep the pairs aligned
my %PDL_TYPE_OF = (
    i8  => 'sbyte',    u8  => 'byte',
    i16 => 'short',    u16 => 'ushort',
    i32 => 'long',     u32 => 'ulong',
    i64 => 'longlong', u64 => 'ulonglong',
    f32 => 'float',    f64 => 'double',
);
#>>>
my %ELEM_TYPE_OF = reverse %PDL_TYPE_OF;

sub _is_pdl ($value) {
    return blessed($value) && $value->isa('PDL');
}

sub _elem_type_of_pdl ($pdl) {
    my $name = "" . $pdl->type;
    $name = _indx_type() if $name eq 'indx';
    return $ELEM_TYPE_OF{$name} // Carp::croak("Unsupported ndarray type: " . $pdl->type);
}

# indx is a signed integer as wide as a pointer.
sub _indx_type () {
    return PDL::Core::howbig(PDL::indx()) == 8 ? 'longlong' : 'long';
}

sub _check_array_size ($self, $bytes) {
    Carp::croak("Array of $bytes bytes exceeds the buffer of $self->{size} bytes") if $bytes > $self->{size};
    return;
}

sub _write_pdl ($self, $pdl, %args) {
    my @dims = reverse $pdl->dims;
    Carp::croak("Invalid rank: " . @dims . " (expected 1 to 3)") unless @dims >= 1 && @dims <= 3;
    Carp::croak("rank $args{rank} does not match the ndarray's " . @dims . " dimensions")
        if defined $args{rank} && $args{rank} != @dims;

    my $type = $args{type}         // _elem_type_of_pdl($pdl);
    my $want = $PDL_TYPE_OF{$type} // Carp::croak("Unknown array element type: $type");
    $pdl = $pdl->convert(PDL::Type->new($want)) if _elem_type_of_pdl($pdl) ne $type;
    $pdl->make_physical;    # slices and other views get their own data

    # Hand the ndarray's own data string to XS: no copy on the host.
    my $data = $pdl->get_dataref;
    $self->_check_array_size(length $$data);
    $self->_put($$data, 0, $args{stream});
    return \@dims;
}

sub _read_pdl ($self, $type, $dims, $into, $stream) {
    my $pdl_type = $PDL_TYPE_OF{$type} // Carp::croak("Unknown array element type: $type");
    my @pdl_dims = reverse @$dims;

    if (defined $into) {
        Carp::croak("into must be an ndarray when reading as 'pdl'") unless _is_pdl($into);
        Carp::croak("into holds " . $into->type . ", expected $pdl_type for $type")
            unless _elem_type_of_pdl($into) eq $type;
    }
    else {
        eval { require PDL::Lite; 1 } or Carp::croak("PDL is required for as => 'pdl': $@");
    }

    # Check the size before allocating or reshaping anything.
    my $bytes = PDL::Core::howbig(PDL::Type->new($pdl_type));
    $bytes *= $_ for @$dims;
    $self->_check_array_size($bytes);

    my $pdl = $into // PDL->new_from_specification(PDL::Type->new($pdl_type), @pdl_dims);
    unless ("@{[ $pdl->dims ]}" eq "@pdl_dims") {

        # Reshaping a slice would cut it off from its parent, which would
        # then not see the data.
        Carp::croak("into is a slice of another ndarray with dims (@{[ $pdl->dims ]}), expected (@pdl_dims)")
            if defined $pdl->trans_parent;
        $pdl->reshape(@pdl_dims);
    }
    $pdl->make_physical;

    $self->_get_into($pdl->get_dataref, $stream);
    $pdl->upd_data;
    return $pdl;
}

1;

__END__

=encoding utf-8

=for stopwords ndarray ndarrays

=head1 NAME

CUDA::DriverAPI::Memory - Methods shared by device and page-locked host buffers

=head1 DESCRIPTION

The base class of L<CUDA::DriverAPI::Buffer> and
L<CUDA::DriverAPI::HostBuffer>. Its methods are documented there.

=cut
