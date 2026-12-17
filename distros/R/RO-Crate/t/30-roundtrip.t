use strict;
use warnings;
use Test::More;
use FindBin qw($Bin);
use JSON::PP;
use RO::Crate;

# A read -> write cycle must preserve every node and every property, so that
# crates produced by other tools survive editing untouched.

sub nodes_by_id {
    my ($data) = @_;
    return { map { $_->{'@id'} => $_ } @{ $data->{'@graph'} } };
}
sub canon { JSON::PP->new->canonical->encode($_[0]) }

sub roundtrip_ok {
    my ($path, $label) = @_;
    open my $fh, '<:raw', $path or do { fail("open $label"); return };
    local $/; my $raw = <$fh>; close $fh;
    my $orig = JSON::PP->new->utf8->decode($raw);

    my $crate = RO::Crate->load($path);
    my $out   = $crate->to_jsonld;

    my $o = nodes_by_id($orig);
    my $n = nodes_by_id($out);

    is(scalar keys %$n, scalar keys %$o, "$label: same node count");

    my $diffs = 0;
    for my $id (keys %$o) {
        if (!exists $n->{$id}) { $diffs++; diag("missing node: $id"); next }
        if (canon($o->{$id}) ne canon($n->{$id})) {
            $diffs++;
            diag("changed node: $id\n  in : " . canon($o->{$id}) . "\n  out: " . canon($n->{$id}));
        }
    }
    is($diffs, 0, "$label: every node round-trips unchanged");

    # @context preserved verbatim (string or array)
    is_deeply($crate->context, $orig->{'@context'}, "$label: \@context preserved");
}

# Bundled fixture (always present).
roundtrip_ok("$Bin/data/complex-metadata.json", 'complex fixture');

# Opportunistic: the ro-crate-py reference crates, when the sibling checkout
# is available in a dev tree. Skipped in a released dist.
my @extra = glob("$Bin/../ro-crate-py/test/test-data/*/ro-crate-metadata.json");
if (@extra) {
    for my $p (@extra) {
        (my $label = $p) =~ s{.*/test-data/}{};
        roundtrip_ok($p, $label);
    }
}
else {
    diag("ro-crate-py reference crates not present; skipping interop round-trips");
}

done_testing;
