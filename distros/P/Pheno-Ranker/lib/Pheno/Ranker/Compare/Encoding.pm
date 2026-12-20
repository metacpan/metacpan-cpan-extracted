package Pheno::Ranker::Compare::Encoding;

use strict;
use warnings;

use Compress::Zlib qw(compress uncompress);
use MIME::Base64 qw(encode_base64 decode_base64);

use Exporter 'import';
our @EXPORT_OK =
  qw(build_variable_index encode_records create_binary_digit_string binary_to_base64 _base64_to_binary);

sub build_variable_index {
    my ( $glob_hash, $weight ) = @_;

    # Assign positions only after all reference records have been seen and
    # any sampling is complete. A later key could sort before an earlier one.
    # Sorting once gives every reference and target the same column order,
    # independent of record order and Perl's hash iteration order.
    # For [Blue, Green, Red, Short, Tall], Red is at position 2 and Tall at 4.
    my @keys = sort keys %$glob_hash;
    my %position;
    @position{@keys} = ( 0 .. $#keys );
    my $index = {
        keys     => \@keys,
        position => \%position,
        zeros    => '0' x scalar @keys,
    };

    # If only Red has weight 3, its bit expands to 111 and Tall moves to
    # position 6: 00101 becomes 0011101. Precompute each span's start and
    # replacement string so a record never needs to scan the entire vocabulary.
    if ( defined $weight ) {
        my $zeros = '';
        my @spans;
        for my $key (@keys) {
            my $width = $glob_hash->{$key};
            push @spans, [ length($zeros), '1' x $width ];
            $zeros .= '0' x $width;
        }
        $index->{spans}          = \@spans;
        $index->{weighted_zeros} = $zeros;
    }
    return $index;
}

sub create_binary_digit_string {
    my ( $export, $weight, $glob_hash, $cmp_hash ) = @_;
    my $index = build_variable_index( $glob_hash, $weight );
    return encode_records( $export, $index, $cmp_hash );
}

sub encode_records {
    my ( $export, $index, $cmp_hash ) = @_;
    my $position = $index->{position};
    my $spans    = $index->{spans};
    my %out_hash;

    for my $individual_id ( keys %$cmp_hash ) {
        my $binary_str          = $index->{zeros};
        my $binary_str_weighted = $index->{weighted_zeros};

        # Start with a full-length zero vector and look up only the record's
        # own keys. Red and Tall turn 00000 into 00101 in either order; absent
        # variables already have the correct bit. With 30 keys in a record
        # and 7,000 in the reference, this takes 30 lookups instead of 7,000.
        # Target-only and sampled-out keys have no position. Position 0 is valid.
        for my $key ( keys %{ $cmp_hash->{$individual_id} } ) {
            my $pos = $position->{$key};
            next unless defined $pos;
            substr( $binary_str, $pos, 1 ) = '1';
            if ($spans) {
                my ( $start, $ones ) = @{ $spans->[$pos] };
                substr( $binary_str_weighted, $start, length($ones) ) = $ones;
            }
        }

        $binary_str_weighted = $binary_str unless $spans;

        $out_hash{$individual_id}{binary_digit_string} = $binary_str;
        $out_hash{$individual_id}{binary_digit_string_weighted} =
          $binary_str_weighted;

        if ( defined $export ) {

            # Pack the full-length strings before compressing and encoding.
            $out_hash{$individual_id}{zlib_base64_binary_digit_string} =
              binary_to_base64($binary_str);

            $out_hash{$individual_id}{zlib_base64_binary_digit_string_weighted}
              = $spans
              ? binary_to_base64($binary_str_weighted)
              : $out_hash{$individual_id}{zlib_base64_binary_digit_string};
        }

    }
    return \%out_hash;
}

sub binary_to_base64 {
    my $binary_string = shift;

    # Convert binary string (e.g. "0010...") to raw bytes
    my $raw_data = pack( "B*", $binary_string );

  # Compress the raw data (note: compressing very short data may not save space)
    my $compressed = compress($raw_data);

    # Base64 encode the compressed data, without any newline breaks
    return encode_base64( $compressed, "" );
}

sub _base64_to_binary {
    my ( $b64_string, $original_length ) = @_;

    # Decode the Base64 encoded compressed data
    my $compressed_data = decode_base64($b64_string);

    # Decompress the data back to raw bytes
    my $raw_data = uncompress($compressed_data)
      or die "Decompression failed: $Compress::Zlib::gzerrno\n";

    # Convert the raw bytes back into a binary string (sequence of 0s and 1s)
    my $binary_string = unpack( "B*", $raw_data );

    # Trim the binary string to the original length to remove any padded bits
    return substr( $binary_string, 0, $original_length );
}

1;
