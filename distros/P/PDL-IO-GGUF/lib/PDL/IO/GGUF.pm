package PDL::IO::GGUF;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::Core ();
use PDL::Lite ();
use PDL::Types ();

our $VERSION   = '0.017';
our @EXPORT_OK = qw(rgguf wgguf gguf_header);

# GGUF v3 constants
use constant {
    GGUF_MAGIC         => 'GGUF',
    GGUF_VERSION       => 3,
    GGUF_DEFAULT_ALIGN => 32,
    GGUF_TYPE_UINT32   => 4,
    GGUF_TYPE_FLOAT32  => 6,
    GGUF_TYPE_STRING   => 8,
    GGML_TYPE_F32      => 0,
    GGML_TYPE_I8       => 24,
    GGML_TYPE_I16      => 25,
    GGML_TYPE_I32      => 26,
    GGML_TYPE_I64      => 27,
    GGML_TYPE_F64      => 28,
};

my %GGML_TO_PDL = (
    GGML_TYPE_F32() => [ PDL::float(),    4 ],
    GGML_TYPE_I8()  => [ PDL::sbyte(),    1 ],
    GGML_TYPE_I16() => [ PDL::short(),    2 ],
    GGML_TYPE_I32() => [ PDL::long(),     4 ],
    GGML_TYPE_I64() => [ PDL::longlong(), 8 ],
    GGML_TYPE_F64() => [ PDL::double(),   8 ],
);

my %PDL_TO_GGML = (
    float    => GGML_TYPE_F32(),
    sbyte    => GGML_TYPE_I8(),
    short    => GGML_TYPE_I16(),
    long     => GGML_TYPE_I32(),
    longlong => GGML_TYPE_I64(),
    double   => GGML_TYPE_F64(),
);

use constant {
    MAX_KV_COUNT     => 1_000_000,
    MAX_TENSOR_COUNT => 1_000_000,
    MAX_NDIMS        => 16,
    MAX_STR_LEN      => 16 * 1024 * 1024,
    MAX_SAFE_INT     => 9_007_199_254_740_991, # 2^53 - 1
};

sub _read_exact {
    my ($fh, $len) = @_;
    croak 'Invalid negative read length' if !defined $len || $len < 0;
    return '' if $len == 0;
    my $buf = '';
    my $n   = read($fh, $buf, $len);
    croak "Unexpected EOF reading GGUF ($len bytes)" unless defined $n && $n == $len;
    return $buf;
}

sub _read_str {
    my ($fh, $file_size) = @_;
    my $len = unpack('Q<', _read_exact($fh, 8));
    croak "GGUF string length $len exceeds limit"
        if $len > MAX_STR_LEN || (defined $file_size && $len > $file_size);
    return _read_exact($fh, $len);
}

sub _read_kv_val {
    my ($fh, $vtype, $file_size) = @_;
    return unpack('C',  _read_exact($fh, 1)) if $vtype == 0;
    return unpack('c',  _read_exact($fh, 1)) if $vtype == 1;
    return unpack('S<', _read_exact($fh, 2)) if $vtype == 2;
    return unpack('s<', _read_exact($fh, 2)) if $vtype == 3;
    return unpack('L<', _read_exact($fh, 4)) if $vtype == 4;
    return unpack('l<', _read_exact($fh, 4)) if $vtype == 5;
    return unpack('f<', _read_exact($fh, 4)) if $vtype == 6;
    return unpack('C',  _read_exact($fh, 1)) ? 1 : 0 if $vtype == 7;
    return _read_str($fh, $file_size) if $vtype == 8;
    if ($vtype == 9) {
        my $elem_type = unpack('L<', _read_exact($fh, 4));
        my $count     = unpack('Q<', _read_exact($fh, 8));
        croak "GGUF array count $count exceeds file size"
            if defined $file_size && $count > $file_size;
        my @arr;
        for (1 .. $count) {
            push @arr, _read_kv_val($fh, $elem_type, $file_size);
        }
        return \@arr;
    }
    return unpack('Q<', _read_exact($fh, 8)) if $vtype == 10;
    return unpack('q<', _read_exact($fh, 8)) if $vtype == 11;
    return unpack('d<', _read_exact($fh, 8)) if $vtype == 12;
    croak "Unsupported GGUF metadata value type: $vtype";
}

sub _parse_header_fh {
    my ($fh) = @_;
    my $file_size = -s $fh;
    croak 'Cannot determine GGUF file size' unless defined $file_size;

    my $magic = _read_exact($fh, 4);
    croak "Invalid GGUF magic: '$magic'" unless $magic eq GGUF_MAGIC;
    my $version      = unpack('L<', _read_exact($fh, 4));
    my $tensor_count = unpack('Q<', _read_exact($fh, 8));
    my $kv_count     = unpack('Q<', _read_exact($fh, 8));

    croak "GGUF tensor_count $tensor_count exceeds limit"
        if $tensor_count > MAX_TENSOR_COUNT || $tensor_count > $file_size;
    croak "GGUF kv_count $kv_count exceeds limit"
        if $kv_count > MAX_KV_COUNT || $kv_count > $file_size;

    my %kv;
    for (1 .. $kv_count) {
        my $key   = _read_str($fh, $file_size);
        my $vtype = unpack('L<', _read_exact($fh, 4));
        $kv{$key} = _read_kv_val($fh, $vtype, $file_size);
    }

    my @tensors;
    for (1 .. $tensor_count) {
        my $name   = _read_str($fh, $file_size);
        my $n_dims = unpack('L<', _read_exact($fh, 4));
        croak "GGUF ndarray '$name' n_dims $n_dims exceeds limit"
            if $n_dims > MAX_NDIMS;
        my @dims;
        for (1 .. $n_dims) {
            push @dims, unpack('Q<', _read_exact($fh, 8));
        }
        my $ggml_type = unpack('L<', _read_exact($fh, 4));
        my $offset    = unpack('Q<', _read_exact($fh, 8));
        push @tensors, {
            name   => $name,
            dims   => \@dims,
            type   => $ggml_type,
            offset => $offset,
        };
    }

    my $align = $kv{'general.alignment'} || GGUF_DEFAULT_ALIGN;
    croak "Invalid GGUF alignment: $align" unless $align > 0;
    my $pos   = tell($fh);
    my $pad   = ($align - ($pos % $align)) % $align;
    my $data_offset = $pos + $pad;

    return {
        version     => $version,
        metadata    => \%kv,
        tensors     => \@tensors,
        data_offset => $data_offset,
        file_size   => $file_size,
    };
}

sub gguf_header {
    my ($file) = @_;
    croak 'Filename required' unless defined $file;
    open my $fh, '<:raw', $file or croak "Cannot open '$file': $!";
    my $hdr = _parse_header_fh($fh);
    close $fh;
    return $hdr;
}

sub rgguf {
    my ($file) = @_;
    croak 'Filename required' unless defined $file;
    open my $fh, '<:raw', $file or croak "Cannot open '$file': $!";
    my $hdr       = _parse_header_fh($fh);
    my $file_size = $hdr->{file_size};

    my %out;
    for my $t (@{ $hdr->{tensors} }) {
        my $spec = $GGML_TO_PDL{ $t->{type} }
            // croak "Unsupported GGML ndarray type $t->{type} for '$t->{name}'";
        my ($pdl_type, $elem_bytes) = @{$spec};
        my $nelem = 1;
        for my $d (@{ $t->{dims} }) {
            croak "Invalid dimension $d for ndarray '$t->{name}'" if $d < 0;
            croak "Element count overflow for ndarray '$t->{name}'"
                if $d > 0 && $nelem > int(MAX_SAFE_INT / $d);
            $nelem *= $d;
        }
        croak "Byte size overflow for ndarray '$t->{name}'"
            if $nelem > int(MAX_SAFE_INT / $elem_bytes);
        my $byte_len = $nelem * $elem_bytes;

        my $offset = $t->{offset};
        croak "Invalid ndarray offset for '$t->{name}'"
            if $offset < 0 || $offset > $file_size;
        my $abs_offset = $hdr->{data_offset} + $offset;
        croak "Ndarray '$t->{name}' exceeds file size ($abs_offset + $byte_len > $file_size)"
            if $abs_offset > $file_size || $byte_len > $file_size - $abs_offset;

        seek($fh, $abs_offset, 0) or croak "seek failed: $!";
        my $raw = _read_exact($fh, $byte_len);

        my $pdl = PDL->zeroes($pdl_type, @{ $t->{dims} });
        my $expected = $pdl->nelem * PDL::Core::howbig($pdl->type);
        croak "Raw payload length mismatch for '$t->{name}'"
            unless length($raw) == $expected;
        ${ $pdl->get_dataref } = $raw;
        $pdl->upd_data;
        $pdl->sethdr({
            name   => $t->{name},
            format => 'gguf',
            meta   => { %{ $hdr->{metadata} || {} }, ggml_type => $t->{type} },
        });
        $out{ $t->{name} } = $pdl;
    }

    close $fh;
    return wantarray ? (\%out, $hdr->{metadata}) : \%out;
}

sub wgguf {
    my ($file, $tensors, $metadata) = @_;
    croak 'Filename and ndarray hashref required'
        unless defined $file && ref($tensors) eq 'HASH';

    my %explicit_meta = (ref($metadata) eq 'HASH') ? %{$metadata} : ();
    my %harvested_meta;
    my %meta_source;

    my @names = sort keys %{$tensors};
    for my $name (@names) {
        my $pdl = $tensors->{$name};
        my $hdr = (ref($pdl) && eval { $pdl->isa('PDL') }) ? $pdl->gethdr : undef;
        if (ref($hdr) eq 'HASH' && ref($hdr->{meta}) eq 'HASH') {
            for my $k (sort keys %{ $hdr->{meta} }) {
                next if $k eq 'ggml_type' || exists $explicit_meta{$k};
                my $v = $hdr->{meta}{$k};
                next if ref($v);
                my $str = defined($v) ? "$v" : '';
                if (exists $harvested_meta{$k} && "$harvested_meta{$k}" ne $str) {
                    croak "Conflicting metadata for key '$k' between '$meta_source{$k}' and '$name'";
                }
                $harvested_meta{$k} = $v;
                $meta_source{$k}    = $name;
            }
        }
    }

    my %merged_meta = (%harvested_meta, %explicit_meta);
    $metadata = \%merged_meta;
    my @kv_keys = sort keys %{$metadata};
    my $align = $metadata->{'general.alignment'} || GGUF_DEFAULT_ALIGN;

    my @tensor_entries;
    my @chunks;
    my $rel_offset = 0;

    for my $name (@names) {
        my $pdl = $tensors->{$name};
        croak "Value for '$name' is not a PDL ndarray"
            unless ref($pdl) && eval { $pdl->isa('PDL') };
        my $tname = $pdl->type->ioname;
        my $gtype = $PDL_TO_GGML{$tname};
        croak "Unsupported PDL type '$tname' for GGUF" unless defined $gtype;

        my $contig = $pdl->make_physical;
        my $raw    = ${ $contig->get_dataref };
        my $len    = length($raw);
        my $pad    = ($align - ($len % $align)) % $align;

        push @tensor_entries, {
            name   => $name,
            dims   => [ $contig->dims ],
            type   => $gtype,
            offset => $rel_offset,
        };
        push @chunks, $raw . ("\0" x $pad);
        $rel_offset += $len + $pad;
    }

    open my $fh, '>:raw', $file or croak "Cannot write '$file': $!";
    print {$fh} GGUF_MAGIC;
    print {$fh} pack('L<Q<Q<', GGUF_VERSION, scalar(@tensor_entries), scalar(@kv_keys));

    for my $k (@kv_keys) {
        my $v = $metadata->{$k};
        print {$fh} pack('Q<', length($k)), $k;
        if (defined $v && $v =~ /\A[0-9]+\z/) {
            print {$fh} pack('L<L<', GGUF_TYPE_UINT32, $v);
        } else {
            $v = '' unless defined $v;
            print {$fh} pack('L<Q<', GGUF_TYPE_STRING, length($v)), $v;
        }
    }

    for my $e (@tensor_entries) {
        print {$fh} pack('Q<', length($e->{name})), $e->{name};
        print {$fh} pack('L<', scalar(@{ $e->{dims} }));
        print {$fh} pack('Q<', $_) for @{ $e->{dims} };
        print {$fh} pack('L<Q<', $e->{type}, $e->{offset});
    }

    my $pos = tell($fh);
    my $hdr_pad = ($align - ($pos % $align)) % $align;
    print {$fh} ("\0" x $hdr_pad) if $hdr_pad;
    print {$fh} $_ for @chunks;
    close $fh or croak "Failed closing '$file': $!";
    return 1;
}

1;

__END__

=head1 NAME

PDL::IO::GGUF - Read and write GGUF v3 model weight files as PDL ndarrays

=head1 SYNOPSIS

    use PDL;
    use PDL::IO::GGUF qw(rgguf wgguf gguf_header);

    wgguf('model.gguf', {
        'blk.0.attn_q.weight' => float([[1, 2], [3, 4]]),
    }, { 'general.architecture' => 'llama' });

    my ($tensors, $meta) = rgguf('model.gguf');

=head1 DESCRIPTION

C<PDL::IO::GGUF> provides pure-Perl reading and writing of GGUF v3 binary files
(used by C<llama.cpp> and C<ggml>) directly to and from L<PDL> ndarrays.

=head1 TUTORIAL

This tutorial demonstrates the GGUF v3 model weight and metadata workflow
(analogous to C<gguf-py> / C<llama.cpp> inspection tools) in Perl
and L<PDL>.

=head2 1. Write Tensors and Model Metadata to a GGUF File

=for ref

Pass the output filename, a hashref of named L<PDL> ndarrays, and an optional metadata hashref to C<wgguf>:

Pass the output filename, a hashref of named L<PDL> ndarrays, and an optional
metadata hashref to C<wgguf>:

    use strict;
    use warnings;
    use File::Temp qw(tempfile);
    use PDL;
    use PDL::IO::GGUF qw(rgguf wgguf gguf_header);

    my (undef, $path) = tempfile(SUFFIX => '.gguf', UNLINK => 1);

    my $tensors = {
        'blk.0.attn_q.weight' => float([[0.1, -0.2, 0.3], [0.4, 0.5, -0.6]]),
        'blk.0.attn_norm.bias' => float([0.01, 0.02, 0.03]),
    };
    my $meta = {
        'general.architecture' => 'llama',
        'general.name'         => 'tiny-demo',
        'llama.block_count'    => 1,
    };

    wgguf($path, $tensors, $meta);

=head2 2. Inspect Header Metadata Without Loading Payloads

=for ref

Use C<gguf_header> to inspect the GGUF version, key-value metadata, and ndarray directory (names, dimensions, GGML types, and byte offsets) without reading ndarray data into memory:

Use C<gguf_header> to inspect the GGUF version, key-value metadata, and ndarray
directory (names, dimensions, GGML types, and byte offsets) without reading
ndarray data into memory:

    my $hdr = gguf_header($path);
    print 'GGUF version: ', $hdr->{version}, "\n";
    print 'Architecture: ', $hdr->{metadata}{'general.architecture'}, "\n";

    for my $t (@{ $hdr->{tensors} }) {
        printf "Ndarray %-24s dims=[%s] offset=%d\n",
            $t->{name}, join('x', @{ $t->{dims} }), $t->{offset};
    }

=head2 3. Load Tensors and Run PDL Diagnostics

=for ref

Call C<rgguf> in list context to retrieve both the ndarray hashref and metadata hashref (or in scalar context for just the ndarray hashref):

Call C<rgguf> in list context to retrieve both the ndarray hashref and metadata
hashref (or in scalar context for just the ndarray hashref):

    my ($loaded, $loaded_meta) = rgguf($path);
    my $w = $loaded->{'blk.0.attn_q.weight'};
    printf "Loaded %s: shape=(%s), l2_norm=%.4f\n",
        $loaded_meta->{'general.name'},
        join(',', $w->dims),
        sqrt(($w * $w)->sum);

See C<examples/quickstart.pl> in the distribution for a complete runnable
script.

=head1 TYPES

Supports real numeric ndarray types defined by the GGUF v3 specification
(C<float>, C<double>, C<sbyte>, C<short>, C<long>, C<longlong>, C<byte>,
C<ushort>, C<ulong>, C<ulonglong>). Complex PDL types (C<cfloat>, C<cdouble>)
are not supported because GGUF stores real-valued model weights.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Google LLC

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
