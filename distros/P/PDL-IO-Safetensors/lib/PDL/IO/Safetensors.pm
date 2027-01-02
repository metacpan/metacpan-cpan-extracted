package PDL::IO::Safetensors;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use JSON::MaybeXS qw(encode_json decode_json);
use PDL::Core ();
use PDL::Lite ();
use PDL::Types ();

our $VERSION   = '0.019';
our @EXPORT_OK = qw(rsafetensors wsafetensors safetensors_header);

my %DTYPE_TO_PDL = (
    F64     => PDL::double(),
    F32     => PDL::float(),
    F16     => PDL::ushort(),
    BF16    => PDL::ushort(),
    F8_E4M3 => PDL::byte(),
    BOOL    => PDL::byte(),
    I64     => PDL::longlong(),
    I32     => PDL::long(),
    I16     => PDL::short(),
    U8      => PDL::byte(),
    I8      => PDL::sbyte(),
);

my %LOGICAL_DTYPE_MAP = (
    F16     => 'f16',
    BF16    => 'bf16',
    F8_E4M3 => 'fp8_e4m3',
    BOOL    => 'bool',
);

my %PDL_TO_DTYPE = (
    double   => 'F64',
    float    => 'F32',
    longlong => 'I64',
    long     => 'I32',
    short    => 'I16',
    byte     => 'U8',
    sbyte    => 'I8',
);

my $MAX_HEADER_LEN = 100 * 1024 * 1024; # 100 MB per safetensors spec
my $MAX_SAFE_INT   = 9_007_199_254_740_991; # 2^53 - 1

sub _read_header_fh {
    my ($fh) = @_;
    my $file_size = -s $fh;
    croak 'Cannot determine safetensors file size' unless defined $file_size;
    croak 'Truncated safetensors file' if $file_size < 8;

    my $len_buf;
    my $n = read($fh, $len_buf, 8);
    croak 'Truncated safetensors header length' unless defined $n && $n == 8;
    my $header_len = unpack('Q<', $len_buf);
    croak "Safetensors header length $header_len exceeds 100 MB limit"
        if $header_len > $MAX_HEADER_LEN;
    croak "Safetensors header length $header_len exceeds file size"
        if $header_len > $file_size - 8;

    my $json_buf;
    $n = read($fh, $json_buf, $header_len);
    croak 'Truncated safetensors JSON header' unless defined $n && $n == $header_len;
    my $header = decode_json($json_buf);
    croak 'Safetensors JSON header must be an object' unless ref($header) eq 'HASH';
    return ($header, $header_len, $file_size);
}

sub safetensors_header {
    my ($file) = @_;
    croak 'Filename required' unless defined $file;
    open my $fh, '<:raw', $file or croak "Cannot open '$file': $!";
    my ($header) = _read_header_fh($fh);
    close $fh;
    return $header;
}

sub rsafetensors {
    my ($file, %opts) = @_;
    croak 'Filename required' unless defined $file;
    my $upcast_float = exists $opts{upcast_float} ? $opts{upcast_float} : 0;
    open my $fh, '<:raw', $file or croak "Cannot open '$file': $!";
    my ($header, $header_len, $file_size) = _read_header_fh($fh);

    my $data_start = 8 + $header_len;
    my $file_meta = ref($header->{'__metadata__'}) eq 'HASH'
        ? $header->{'__metadata__'}
        : {};
    my %tensors;

    for my $name (sort keys %{$header}) {
        next if $name eq '__metadata__';
        my $info = $header->{$name};
        croak "Invalid ndarray metadata for '$name'" unless ref($info) eq 'HASH';
        my $dtype = $info->{dtype} // croak "Missing dtype for '$name'";
        my $pdl_type = $DTYPE_TO_PDL{$dtype}
            // croak "Unsupported safetensors dtype '$dtype' for '$name'";
        my $offsets = $info->{data_offsets};
        croak "Invalid data_offsets for '$name'"
            unless ref($offsets) eq 'ARRAY' && scalar(@{$offsets}) == 2;
        my ($start, $end) = @{$offsets};
        croak "Invalid data_offsets values for '$name'"
            unless defined $start && defined $end
                && $start =~ /\A\d+\z/ && $end =~ /\A\d+\z/
                && $start <= $end;
        croak "Ndarray '$name' data_offsets exceed file size"
            if $end > $file_size - $data_start;
        my $byte_len = $end - $start;

        my $raw_shape = $info->{shape} // [];
        croak "Invalid shape for '$name'" unless ref($raw_shape) eq 'ARRAY';
        my $nelem = 1;
        for my $d (@{$raw_shape}) {
            croak "Invalid shape dimension for '$name'"
                unless defined $d && $d =~ /\A\d+\z/;
            croak "Shape overflow for '$name'"
                if $d > 0 && $nelem > int($MAX_SAFE_INT / $d);
            $nelem *= $d;
        }
        my $elem_bytes = PDL::Core::howbig($pdl_type);
        croak "Byte size overflow for '$name'"
            if $nelem > int($MAX_SAFE_INT / $elem_bytes);
        my $expected_bytes = $nelem * $elem_bytes;
        croak "Ndarray '$name' data_offsets length ($byte_len) != expected ($expected_bytes)"
            unless $byte_len == $expected_bytes;

        seek($fh, $data_start + $start, 0) or croak "seek failed: $!";
        my $raw = '';
        if ($byte_len > 0) {
            my $got = read($fh, $raw, $byte_len);
            croak "Truncated ndarray data for '$name'" unless defined $got && $got == $byte_len;
        }
        croak "Payload length mismatch for '$name'" unless length($raw) == $expected_bytes;

        my @shape = reverse @{$raw_shape};
        my $pdl = PDL->zeroes($pdl_type, @shape);
        ${ $pdl->get_dataref } = $raw;
        $pdl->upd_data;
        my $hdr_hash = {
            name   => $name,
            format => 'safetensors',
            meta   => { %{$file_meta} },
        };
        if (exists $LOGICAL_DTYPE_MAP{$dtype}) {
            $hdr_hash->{logical_dtype} = $LOGICAL_DTYPE_MAP{$dtype};
        }
        $pdl->sethdr($hdr_hash);
        $tensors{$name} = $pdl;
    }

    close $fh;
    return \%tensors;
}

sub wsafetensors {
    my ($file, $tensors, $metadata, %opts) = @_;
    croak 'Filename and ndarray hashref required'
        unless defined $file && ref($tensors) eq 'HASH';
    my $dtypes_map = ref($opts{dtypes}) eq 'HASH' ? $opts{dtypes} : {};
    my %logical_to_sf = reverse %LOGICAL_DTYPE_MAP;

    my %header;
    my %explicit_meta = (ref($metadata) eq 'HASH') ? %{$metadata} : ();
    my %harvested_meta;
    my %meta_source;

    my @chunks;
    my $offset = 0;

    for my $name (sort keys %{$tensors}) {
        my $pdl = $tensors->{$name};
        croak "Value for '$name' is not a PDL ndarray"
            unless ref($pdl) && eval { $pdl->isa('PDL') };

        my $hdr = $pdl->gethdr;
        if (ref($hdr) eq 'HASH' && ref($hdr->{meta}) eq 'HASH') {
            for my $k (sort keys %{ $hdr->{meta} }) {
                next if exists $explicit_meta{$k};
                my $v = $hdr->{meta}{$k};
                croak "Metadata key '$k' on ndarray '$name' must be a scalar"
                    if ref($v);
                my $str = defined($v) ? "$v" : '';
                if (exists $harvested_meta{$k} && $harvested_meta{$k} ne $str) {
                    croak "Conflicting metadata for key '$k' between '$meta_source{$k}' and '$name'";
                }
                $harvested_meta{$k} = $str;
                $meta_source{$k}    = $name;
            }
        }

        my $type_name = $pdl->type->ioname;
        if ($type_name eq 'indx' || $pdl->type == PDL::indx()) {
            croak "PDL_IND is not supported for safetensors serialization ('$name'); cast explicitly to long or longlong";
        }
        my $logical = $dtypes_map->{$name}
            // (ref($hdr) eq 'HASH' ? $hdr->{logical_dtype} : undef);
        my $dtype = (defined $logical && exists $logical_to_sf{$logical})
            ? $logical_to_sf{$logical}
            : ($PDL_TO_DTYPE{$type_name}
                // croak "Unsupported PDL type '$type_name' for '$name'");

        my $contig = $pdl->is_inplace ? $pdl : $pdl->make_physical;
        my $raw    = ${ $contig->get_dataref };
        my $len    = length($raw);
        my @shape  = reverse $contig->dims;

        $header{$name} = {
            dtype        => $dtype,
            shape        => \@shape,
            data_offsets => [ $offset, $offset + $len ],
        };
        push @chunks, $raw;
        $offset += $len;
    }

    my %merged_meta = %harvested_meta;
    for my $k (sort keys %explicit_meta) {
        my $v = $explicit_meta{$k};
        croak "Metadata key '$k' must be a scalar" if ref($v);
        $merged_meta{$k} = defined($v) ? "$v" : '';
    }
    if (%merged_meta) {
        $header{'__metadata__'} = \%merged_meta;
    }

    my $json_bytes = encode_json(\%header);
    open my $fh, '>:raw', $file or croak "Cannot write '$file': $!";
    print {$fh} pack('Q<', length($json_bytes));
    print {$fh} $json_bytes;
    for my $chunk (@chunks) {
        print {$fh} $chunk;
    }
    close $fh or croak "Failed closing '$file': $!";
    return 1;
}

1;

__END__

=head1 NAME

PDL::IO::Safetensors - Read and write HuggingFace Safetensors files as PDL ndarrays

=head1 SYNOPSIS

    use PDL;
    use PDL::IO::Safetensors qw(rsafetensors wsafetensors safetensors_header);

    wsafetensors('weights.safetensors', {
        weight => float([[1, 2, 3], [4, 5, 6]]),
        bias   => float([0.1, 0.2]),
    }, { format => 'pt' });

    my $tensors = rsafetensors('weights.safetensors');
    my $header  = safetensors_header('weights.safetensors');

=head1 DESCRIPTION

C<PDL::IO::Safetensors> provides pure-Perl reading and writing of HuggingFace
Safetensors (C<.safetensors>) model weight files directly to and from L<PDL>
ndarrays.

=head1 FUNCTIONS

=head2 wsafetensors($file, \%tensors, [\%metadata])

=for ref

Writes a hashref of named L<PDL> ndarrays to C<$file> in Safetensors format.

Writes a hashref of named L<PDL> ndarrays to C<$file> in Safetensors format.
File-level C<__metadata__> entries are harvested from each ndarray's
C<< $pdl->gethdr->{meta} >> hashref when present; any keys supplied in the
optional C<\%metadata> argument take precedence. Croaks if two tensors carry
conflicting values for the same C<meta> key without an explicit override.

=head2 rsafetensors($file)

=for ref

Reads all ndarrays from C<$file> and returns a hashref mapping ndarray names to L<PDL> ndarrays.

Reads all ndarrays from C<$file> and returns a hashref mapping ndarray names to
L<PDL> ndarrays. Each returned ndarray has its C<hdr> populated as:

    {
        name   => $tensor_name,
        format => 'safetensors',
        meta   => { %file_metadata },
    }

=head2 safetensors_header($file)

=for ref

Reads and returns only the decoded JSON header from C<$file>.

Reads and returns only the decoded JSON header from C<$file>.

=head1 TUTORIAL

This tutorial translates the HuggingFace Safetensors save/load quickstart into
Perl and L<PDL>.

=head2 1. Save Named PDL Tensors to a Safetensors File

=for ref

Pass the output path, a hashref of named L<PDL> ndarrays, and an optional C<__metadata__> hashref to C<wsafetensors>:

Pass the output path, a hashref of named L<PDL> ndarrays, and an optional
C<__metadata__> hashref to C<wsafetensors>:

    use strict;
    use warnings;
    use File::Temp qw(tempfile);
    use PDL;
    use PDL::IO::Safetensors qw(rsafetensors wsafetensors safetensors_header);

    my (undef, $path) = tempfile(SUFFIX => '.safetensors', UNLINK => 1);

    my $tensors = {
        'linear.weight' => float([[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]]),
        'linear.bias'   => float([0.1, -0.2]),
    };

    wsafetensors($path, $tensors, { format => 'pt', framework => 'pdl' });

=head2 2. Inspect the JSON Header Without Loading Ndarray Data

=for ref

Use C<safetensors_header> to inspect metadata, dtypes, row-major shapes, and byte offsets without reading ndarray payloads:

Use C<safetensors_header> to inspect metadata, dtypes, row-major shapes, and
byte offsets without reading ndarray payloads:

    my $hdr = safetensors_header($path);
    print 'Format: ', $hdr->{__metadata__}{format}, "\n";
    for my $name (sort grep { $_ ne '__metadata__' } keys %{$hdr}) {
        my $info = $hdr->{$name};
        printf "Ndarray %-15s dtype=%-3s shape=[%s] bytes=%d\n",
            $name,
            $info->{dtype},
            join(',', @{ $info->{shape} }),
            $info->{data_offsets}[1] - $info->{data_offsets}[0];
    }

=head2 3. Load Tensors Back into PDL

=for ref

Use C<rsafetensors> to load all tensors into a hashref of L<PDL> ndarrays and perform vectorized operations:

Use C<rsafetensors> to load all tensors into a hashref of L<PDL> ndarrays and
perform vectorized operations:

    my $loaded = rsafetensors($path);
    my $w = $loaded->{'linear.weight'};
    my $b = $loaded->{'linear.bias'};

    printf "Weight dims: (%s), bias sum: %.2f\n",
        join(',', $w->dims), $b->sum;

See C<examples/quickstart.pl> in the distribution for a complete runnable
script.

=head1 TYPES

Supports real numeric ndarray dtypes defined by the Safetensors specification
(C<F32>/C<float>, C<F64>/C<double>, C<I8>/C<sbyte>, C<U8>/C<byte>,
C<I16>/C<short>, C<U16>/C<ushort>, C<I32>/C<long>, C<U32>/C<ulong>,
C<I64>/C<longlong>, C<U64>/C<ulonglong>). Complex types are not part of the
Safetensors format specification.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Google LLC

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
