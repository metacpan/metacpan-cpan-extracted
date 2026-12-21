use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use JSON::PP;
use DKIM2TestKeys;
use Mail::DKIM2;

# The shared -12 vectors every verifier judges the same way
# (util/gen-spec11-vectors.pl). Only in the interop repository, not in the
# CPAN distribution.
my $dir  = "$FindBin::Bin/../../vectors";
my $file = "$dir/spec-11.json";
plan skip_all => 'vectors/spec-11.json not present' unless -e $file;

sub slurp { open my $fh, '<:raw', $_[0] or die "$_[0]: $!"; local $/; <$fh> }

for my $c (@{ decode_json(slurp($file))->{cases} }) {
    my $v = Mail::DKIM2::Verifier->new(SkipTimestampCheck => 1,
        AcceptLocalPass => $c->{accept_localpass} || [],
        PubkeyCallback => DKIM2TestKeys::pubkey_callback())->load(slurp("$dir/$c->{file}"));
    is($v->result, $c->{result}, "$c->{name}: $c->{result}");
    is($v->details, $c->{detail}, "$c->{name}: detail") if defined $c->{detail};
}

done_testing;
