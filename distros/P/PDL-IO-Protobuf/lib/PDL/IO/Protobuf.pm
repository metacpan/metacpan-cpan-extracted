package PDL::IO::Protobuf;

use 5.010;
use strict;
use warnings;
use Carp         qw(croak);
use Exporter     qw(import);
use Scalar::Util qw(blessed);

our $VERSION = '0.017';

our @EXPORT = qw(
    rprotobuf
    wprotobuf
);

our @EXPORT_OK = qw(
    rprotobuf
    wprotobuf
    from_protobuf
    to_protobuf
    pdl_type_for_proto_type
);

my %PROTO_TO_PDL_TYPE = (
    double   => 'double',
    float    => 'float',
    int32    => 'long',
    sint32   => 'long',
    sfixed32 => 'long',
    uint32   => 'ulong',
    fixed32  => 'ulong',
    int64    => 'longlong',
    sint64   => 'longlong',
    sfixed64 => 'longlong',
    uint64   => 'ulonglong',
    fixed64  => 'ulonglong',
    bool     => 'byte',
);

sub pdl_type_for_proto_type {
    my ($proto_type) = @_;
    return unless defined $proto_type;
    return $PROTO_TO_PDL_TYPE{ lc($proto_type) };
}

sub _require_pdl {
    require PDL::Core;
    require PDL::Types;
    require PDL::Slices;
    return;
}

sub _pdl_type_obj {
    my ($type_name) = @_;
    _require_pdl();
    my $type = eval { PDL::Type->new($type_name) };
    croak 'Unsupported PDL type: ' . $type_name unless $type;
    return $type;
}

sub from_protobuf {
    my ($msg, $field, %opts) = @_;
    croak 'Protobuf message object is required' unless defined $msg;
    croak 'Field name is required' unless defined $field && length $field;

    _require_pdl();

    my $values;
    if (blessed($msg) && $msg->can($field)) {
        $values = $msg->$field();
    } elsif (ref($msg) eq 'HASH' && exists $msg->{$field}) {
        $values = $msg->{$field};
    } else {
        croak 'Field "' . $field . '" not found on message';
    }

    my @arr = ref($values) eq 'ARRAY' ? @$values : ($values);

    my $pdl_type_name = $opts{type};
    if (!$pdl_type_name && $opts{proto_type}) {
        $pdl_type_name = pdl_type_for_proto_type($opts{proto_type})
            or croak 'Unsupported proto_type: ' . $opts{proto_type};
    }
    $pdl_type_name ||= 'double';

    my $pdl = PDL::Core::pdl(_pdl_type_obj($pdl_type_name), \@arr);

    if (my $dims = $opts{dims}) {
        croak 'dims must be an arrayref' unless ref($dims) eq 'ARRAY';
        $pdl = $pdl->reshape(@$dims);
    }

    $pdl->sethdr({
        name   => $field,
        format => 'protobuf',
        meta   => {
            (defined $opts{doc_string} ? (doc_string => $opts{doc_string}) : ()),
            (defined $opts{proto_type} ? (proto_type => $opts{proto_type}) : ()),
        },
    });

    return $pdl;
}

sub to_protobuf {
    my ($pdl, $class_or_msg, $field, %opts) = @_;
    croak 'PDL ndarray is required' unless defined $pdl;
    croak 'Target Protobuf class or message is required' unless defined $class_or_msg;
    croak 'Field name is required' unless defined $field && length $field;

    my @flat = $pdl->flat->list;

    my $msg;
    if (ref($class_or_msg)) {
        $msg = $class_or_msg;
        if ($msg->can($field)) {
            $msg->$field(\@flat);
        } elsif (ref($msg) eq 'HASH') {
            $msg->{$field} = \@flat;
        } else {
            croak 'Cannot set field "' . $field . '" on message';
        }
    } else {
        $msg = $class_or_msg->new($field => \@flat, %{ $opts{extra_fields} || {} });
    }

    return $msg;
}

sub rprotobuf {
    my ($source, $class, $field, %opts) = @_;
    croak 'Source file path or filehandle is required' unless defined $source;
    croak 'Protobuf message class is required' unless defined $class && length $class;
    croak 'Field name is required' unless defined $field && length $field;

    my $bytes;
    if (ref($source)) {
        local $/;
        $bytes = <$source>;
    } else {
        open my $fh, '<:raw', $source or croak 'Cannot open ' . $source . ': ' . $!;
        local $/;
        $bytes = <$fh>;
        close $fh;
    }

    my $msg = $class->parse($bytes);
    return from_protobuf($msg, $field, %opts);
}

sub wprotobuf {
    my ($pdl, $dest, $class_or_msg, $field, %opts) = @_;
    croak 'PDL ndarray is required' unless defined $pdl;
    croak 'Destination file path or filehandle is required' unless defined $dest;

    my $msg   = to_protobuf($pdl, $class_or_msg, $field, %opts);
    my $bytes = $msg->serialize();

    if (ref($dest)) {
        print {$dest} $bytes or croak 'Cannot write to filehandle: ' . $!;
    } else {
        open my $fh, '>:raw', $dest or croak 'Cannot open ' . $dest . ' for writing: ' . $!;
        print {$fh} $bytes or croak 'Cannot write ' . $dest . ': ' . $!;
        close $fh or croak 'Cannot close ' . $dest . ': ' . $!;
    }

    return $msg;
}

1;

__END__

=encoding UTF-8

=head1 NAME

PDL::IO::Protobuf - Read and write PDL ndarrays from Protocol Buffers

=head1 VERSION

Version 0.016

=head1 SYNOPSIS

    use PDL;
    use PDL::IO::Protobuf qw(rprotobuf wprotobuf from_protobuf to_protobuf);
    use My::Embedding::Vector;

    # Convert a PDL ndarray to a Protobuf message and write to disk
    my $vec = float([0.12, -0.45, 0.88, 0.31]);
    wprotobuf($vec, 'embedding.pb', 'My::Embedding::Vector', 'values');

    # Read a binary .pb file directly into a PDL ndarray
    my $loaded = rprotobuf('embedding.pb', 'My::Embedding::Vector', 'values',
        proto_type => 'float',
    );

    # Convert in-memory Protobuf messages (e.g. from Google::gRPC / Vertex AI)
    my $matrix = from_protobuf($msg, 'values',
        proto_type => 'float',
        dims       => [2, 2],
    );
    my $out_msg = to_protobuf($matrix, 'My::Embedding::Vector', 'values');

=head1 DESCRIPTION

C<PDL::IO::Protobuf> bridges L<PDL> (Perl Data Language) ndarrays and
L<Protobuf> messages backed by Google's C<upb> C/XS engine (or pure-Perl
fallback). It provides L<PDL::IO>-style functions (L</rprotobuf>,
L</wprotobuf>) as well as in-memory converters (L</from_protobuf>,
L</to_protobuf>) for working with repeated numeric fields such as ML
embeddings, sensor time series, and scientific tensors.

=head1 FUNCTIONS

=head2 rprotobuf

=for ref
<<<<<<< HEAD

my $pdl = rprotobuf('data.pb', 'My::Message', 'values', proto_type => 'float');

    my $pdl = rprotobuf('data.pb', 'My::Message', 'values', proto_type => 'float');
=======
>>>>>>> upstream/main

Read one field of a binary Protocol Buffers file as an ndarray.

=for usage

<<<<<<< HEAD
=for ref

wprotobuf($pdl, 'data.pb', 'My::Message', 'values');

    wprotobuf($pdl, 'data.pb', 'My::Message', 'values');
=======
    my $pdl = rprotobuf($file, 'My::Message', 'values',
        proto_type => 'float');
    my $pdl = rprotobuf($fh, 'My::Message', 'values', %options);
>>>>>>> upstream/main

Reads all bytes from a file name or open filehandle, parses them with
C<< $class->parse($bytes) >>, and converts the field with L</from_protobuf>,
which describes the options. Load the message class first, and set a
filehandle to binary mode. Dies if the file cannot be opened.

=head2 wprotobuf

=for ref

Write an ndarray to a binary Protocol Buffers file as one field of a message.

=for usage

    my $msg = wprotobuf($pdl, $file, 'My::Message', 'values');
    my $msg = wprotobuf($pdl, $fh, $message, 'values');

Builds the message with L</to_protobuf>, which describes the options, and
writes the bytes from C<< $msg->serialize >> to a file name or open filehandle.
Returns the message. Dies if the file cannot be written.

=head2 from_protobuf

=for ref

Convert a numeric field of a message to an ndarray.

=for usage

=for ref

my $pdl = from_protobuf($msg, 'values', proto_type => 'float', # or type => 'float' dims => [128, 64], # optional reshape dimensions );

    my $pdl = from_protobuf($msg, 'values',
        proto_type => 'float',   # or type => 'float'
        dims       => [128, 64],
    );

C<$msg> is a message object with an accessor for the field, or a hashref. The
result is 1-D unless C<dims> is given. A single value gives an ndarray with one
element. Options:

=over 4

=item * C<type>: PDL type name. Takes precedence over C<proto_type>.

=item * C<proto_type>: Protocol Buffers type name, such as C<int32>; see
L</TYPE MAPPING>.

=item * C<dims>: arrayref of dimensions, first PDL dimension first. The size is
not checked: C<reshape> cuts the data off or pads it with zeros.

=item * C<doc_string>: text to keep in the header.

=back

Without C<type> or C<proto_type> the ndarray is C<double>; the type of the
field in the message is not looked up. The header has the keys C<name> (the
field), C<format> (C<protobuf>), and C<meta>, which holds C<doc_string> and
C<proto_type> if given. Dies if the field does not exist or a type is not
known.

=head2 to_protobuf

=for ref

Store an ndarray in a field of a message.

=for usage

=for ref

my $msg = to_protobuf($pdl, 'My::Message', 'values', extra_fields => { id => 'vec-1' }, );

    my $msg = to_protobuf($pdl, 'My::Message', 'values',
        extra_fields => { id => 'vec-1' },
    );
    to_protobuf($pdl, $message, 'values');

The values are stored as a flat list, first PDL dimension fastest. The
dimensions are not stored. Given a class name, it calls
C<< $class->new >> with the field and any C<extra_fields>. Given an object, it
sets the field on that object and ignores C<extra_fields>. Returns the message.
Dies if the object has no such field. A plain, unblessed hashref does not work
here.

=head2 pdl_type_for_proto_type

=for ref

<<<<<<< HEAD
Returns the corresponding PDL type name for a Protocol Buffers scalar type (e.g.

Returns the corresponding PDL type name for a Protocol Buffers scalar type
(e.g. C<float> =E<gt> C<float>, C<int32> =E<gt> C<long>,
C<int64> =E<gt> C<longlong>, C<bool> =E<gt> C<byte>).
=======
Return the PDL type name for a Protocol Buffers scalar type name.

=for usage

    my $name = pdl_type_for_proto_type('int64');    # longlong

Case does not matter. Returns C<undef> for a type that is not in
L</TYPE MAPPING>, such as C<string>.
>>>>>>> upstream/main

=head1 TYPE MAPPING

=over 4

=item * C<double> =E<gt> C<double>

=item * C<float> =E<gt> C<float>

=item * C<int32>, C<sint32>, C<sfixed32> =E<gt> C<long>

=item * C<uint32>, C<fixed32> =E<gt> C<ulong>

=item * C<int64>, C<sint64>, C<sfixed64> =E<gt> C<longlong>

=item * C<uint64>, C<fixed64> =E<gt> C<ulonglong>

=item * C<bool> =E<gt> C<byte>

=back

=head1 SEE ALSO

L<PDL>, L<Protobuf>, L<Protobuf::Message>, L<Protobuf::Arena>

=head1 TUTORIAL

This tutorial walks through Protocol Buffers binary serialization and
deserialization of L<PDL> ndarrays, covering both on-disk C<.pb> files
(C<wprotobuf> / C<rprotobuf>) and in-memory message objects
(C<to_protobuf> / C<from_protobuf>).

=head2 1. Serialize a PDL Ndarray to a Binary Protobuf File

=for ref

Given any Protobuf message class implementing C<new>, field accessors, C<serialize>, and C<parse> (such as classes generated by L<Protobuf>):

Given any Protobuf message class implementing C<new>, field accessors,
C<serialize>, and C<parse> (such as classes generated by L<Protobuf>):

    use strict;
    use warnings;
    use File::Temp qw(tempfile);
    use PDL;
    use PDL::IO::Protobuf qw(
        rprotobuf wprotobuf from_protobuf to_protobuf pdl_type_for_proto_type
    );

    my $weights = double([1.5, 2.5, 3.5, 4.5]);
    my ($fh, $pb_path) = tempfile(SUFFIX => '.pb', UNLINK => 1);
    close $fh;

    my $msg = wprotobuf($weights, $pb_path, 'My::Embedding::Vector', 'values');

=head2 2. Read and Reshape from a Binary Protobuf File

=for ref

Use C<rprotobuf> with C<proto_type> (mapped via C<pdl_type_for_proto_type>) and optional C<dims> to restore the ndarray shape:

Use C<rprotobuf> with C<proto_type> (mapped via C<pdl_type_for_proto_type>)
and optional C<dims> to restore the ndarray shape:

    my $matrix = rprotobuf(
        $pb_path,
        'My::Embedding::Vector',
        'values',
        proto_type => 'double',
        dims       => [2, 2],
    );
    print 'Restored 2x2 matrix: ', $matrix, "\n";

=head2 3. In-Memory Message Conversion

=for ref

When exchanging messages over RPC (e.g., gRPC or Vertex AI), convert directly between L<PDL> ndarrays and message objects without touching disk:

When exchanging messages over RPC (e.g., gRPC or Vertex AI), convert directly
between L<PDL> ndarrays and message objects without touching disk:

    my $out_msg = to_protobuf(
        $matrix * 2.0,
        'My::Embedding::Vector',
        'values',
        extra_fields => { id => 'scaled-v1' },
    );
    my $scaled = from_protobuf($out_msg, 'values',
        proto_type => 'double',
        dims       => [2, 2],
    );

See C<examples/quickstart.pl> in the distribution for a complete self-contained
runnable script.

=head1 TYPES

Supports real numeric PDL types mapped to Protocol Buffers scalar wire types
(C<float>, C<double>, C<long>, C<ulong>, C<longlong>, C<ulonglong>, C<byte>,
C<short>). Complex numbers are not natively represented in Protocol Buffers
scalar fields.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Google LLC

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
