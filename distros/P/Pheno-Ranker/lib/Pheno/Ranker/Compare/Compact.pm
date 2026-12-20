package Pheno::Ranker::Compare::Compact;

use strict;
use warnings;
use feature 'bitwise';
no warnings 'experimental::bitwise';

use Compress::Raw::Zlib qw(Z_OK Z_STREAM_END);
use Digest::SHA qw(sha256_hex);
use JSON::XS qw(encode_json);
use MIME::Base64 qw(encode_base64 decode_base64);
use Pheno::Ranker::Compare::Encoding qw(binary_to_base64 build_variable_index);

use Exporter 'import';
our @EXPORT_OK = qw(compact_reference load_reference is_compact);

use constant FORMAT => 'pheno-ranker-compact-v1';

sub compact_reference {
    my ( $glob, $records ) = @_;
    my @keys = sort keys %$glob;
    return {
        format         => FORMAT,
        bit_length     => scalar @keys,
        feature_sha256 => sha256_hex(encode_json(\@keys)),
        vectors        => {
            map { $_ => binary_to_base64( $records->{$_}{binary_digit_string} ) }
              keys %$records
        },
    };
}

sub is_compact { return ref( $_[0] ) eq __PACKAGE__ }

sub load_reference {
    my ( $data, $glob, $ref ) = @_;
    die "Unsupported compact reference format\n"
      unless ref($data) eq 'HASH' && ($data->{format} // '') eq FORMAT;
    die "Invalid compact reference dictionaries\n"
      unless ref($glob) eq 'HASH' && ref($ref) eq 'HASH';

    my $index = build_variable_index($glob);
    my $width = scalar @{$index->{keys}};
    die "Compact reference does not match the global feature dictionary\n"
      unless ($data->{bit_length} // '') eq "$width"
          && ($data->{feature_sha256} // '') eq sha256_hex(encode_json($index->{keys}));
    # Compare copies so that numeric weights stay numbers on JSON re-export.
    for my $key (keys %$glob) {
        my $weight = $glob->{$key};
        die "Compact references require unit weights\n" unless defined $weight && $weight eq '1';
    }

    my $rows = $data->{vectors};
    die "Compact reference record IDs do not match the reference data\n"
      unless ref($rows) eq 'HASH' && keys %$rows == keys %$ref
          && !grep { !exists $ref->{$_} } keys %$rows;

    # Limit inflation to one packed vector, not an arbitrary size supplied by
    # the cache. An extra byte leaves room to consume the zlib trailer.
    my $bytes = int( ($width + 7) / 8 );
    my $inflate = Compress::Raw::Zlib::Inflate->new(
        -LimitOutput => 1, -Bufsize => $bytes + 1 );
    for my $id (keys %$rows) {
        my $encoded = $rows->{$id};
        die "Invalid compact vector for <$id>\n" unless defined $encoded && !ref $encoded;
        my $compressed = decode_base64($encoded);
        my $packed;
        die "Invalid compact vector for <$id>\n"
          unless encode_base64($compressed, '') eq $encoded
              && $inflate->inflate($compressed, $packed) == Z_STREAM_END
              && !length($compressed) && length($packed) == $bytes
              && $inflate->inflateReset == Z_OK;

        # B* writes the most significant bit first; vec counts from the least
        # significant bit. Check each recorded feature, then the total so no
        # extra set bits (including padding) or swapped records can slip in.
        my $features = $ref->{$id};
        die "Compact vector does not match reference <$id>\n"
          unless ref($features) eq 'HASH' && unpack('%32b*', $packed) == keys %$features;
        for my $key (keys %$features) {
            my $pos = $index->{position}{$key};
            die "Compact vector does not match reference <$id>\n"
              unless defined $pos && vec($packed, $pos ^ 7, 1);
        }
        $rows->{$id} = { packed => $packed, encoded => $encoded, width => $width };
    }
    return ( bless($rows, __PACKAGE__), $index );
}

# Expand a single row only for alignment, debugging or public export.
sub record {
    my ( $self, $id ) = @_;
    my $row = $self->{$id};
    my $bits = unpack("B$row->{width}", $row->{packed});
    return {
        binary_digit_string                      => $bits,
        binary_digit_string_weighted             => $bits,
        zlib_base64_binary_digit_string          => $row->{encoded},
        zlib_base64_binary_digit_string_weighted => $row->{encoded},
    };
}

sub patient_scorer {
    my ( $self, $bits ) = @_;
    my $target = pack('B*', $bits);
    my $count = unpack('%32b*', $target);
    return sub {
        my $row = $self->{$_[0]};
        die "The binary strings must have the same length\n" if length($bits) != $row->{width};
        my $shared = unpack('%32b*', $row->{packed} &. $target);
        my $union = unpack('%32b*', $row->{packed}) + $count - $shared;
        # Patient statistics use full precision, not the rounded matrix value.
        return ( $union - $shared, $union ? $shared / $union : 0,
            $row->{width} - $union, $shared );
    };
}

1;
