use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use JSON::MaybeXS qw(encode_json);
use PDL::IO::Safetensors qw(rsafetensors safetensors_header);

sub _write_st {
    my ($header_len_override, $json_str, $payload) = @_;
    my ($fh, $path) = tempfile(SUFFIX => '.safetensors', UNLINK => 1);
    binmode $fh;
    my $hlen = defined $header_len_override ? $header_len_override : length($json_str);
    print $fh pack('Q<', $hlen) . $json_str . ($payload // '');
    close $fh;
    return $path;
}

# 1. header_len > 100 MB
{
    my $path = _write_st(200 * 1024 * 1024, '{}', '');
    eval { safetensors_header($path) };
    like($@, qr/100 MB|exceeds/i, 'rejects header_len > 100 MB');
}

# 2. Inverted data_offsets
{
    my $hdr = encode_json({ a => { dtype => 'F32', shape => [2], data_offsets => [8, 0] } });
    my $path = _write_st(undef, $hdr, "\0" x 8);
    eval { rsafetensors($path) };
    like($@, qr/data_offsets/i, 'rejects inverted data_offsets');
}

# 3. Negative dimension
{
    my $hdr = encode_json({ a => { dtype => 'F32', shape => [-2], data_offsets => [0, 8] } });
    my $path = _write_st(undef, $hdr, "\0" x 8);
    eval { rsafetensors($path) };
    like($@, qr/dimension|shape/i, 'rejects negative shape dimension');
}

# 4. data_offsets length mismatching shape * dtype_size
{
    my $hdr = encode_json({ a => { dtype => 'F32', shape => [4], data_offsets => [0, 4] } });
    my $path = _write_st(undef, $hdr, "\0" x 4);
    eval { rsafetensors($path) };
    like($@, qr/length.*!=|expected/i, 'rejects data_offsets/shape size mismatch');
}

done_testing;
