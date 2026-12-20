use v5.24;
use warnings;
use experimental 'signatures';
use JSON::PP qw(decode_json);
use Digest::SHA qw(sha256_hex);
use IO::Uncompress::Gunzip qw(gunzip $GunzipError);

sub read_json ($file) {
    open my $fh, '<:raw', $file or die "$file: $!";
    local $/;
    return decode_json(<$fh>);
}

sub vector ($project, $path) {
    state $manifest = read_json('t/vectors/manifest.json');
    gunzip "t/vectors/$project/$path.gz" => \my $json or die $GunzipError;
    die "Checksum mismatch for $path" unless
        sha256_hex($json) eq $manifest->{$project}{sha256}{$path};
    return decode_json($json);
}

sub octets ($hex, $length = undef) {
    die 'Malformed hex' unless defined $hex && $hex =~ /\A(?:[0-9a-fA-F]{2})*\z/;
    die 'Unexpected vector length' if defined $length && length($hex) != 2 * $length;
    return pack 'H*', $hex;
}

sub fixed_sign ($key, $rnd, @input) {
    die 'Invalid randomness' unless length $rnd == 32;
    no warnings 'redefine';
    local *Crypt::SysRandom::random_bytes = sub ($n) {
        die 'Unexpected RNG request' unless $n == 32;
        return $rnd;
    };
    return $key->sign(@input);
}

1;
