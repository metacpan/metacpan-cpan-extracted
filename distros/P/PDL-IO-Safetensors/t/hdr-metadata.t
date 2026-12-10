use strict;
use warnings;
use File::Temp qw(tempfile);
use Test::More;
use PDL::LiteF;
use PDL::IO::Safetensors qw(rsafetensors wsafetensors safetensors_header);

my (undef, $path1) = tempfile(SUFFIX => '.safetensors', UNLINK => 1);
my (undef, $path2) = tempfile(SUFFIX => '.safetensors', UNLINK => 1);
my (undef, $path3) = tempfile(SUFFIX => '.safetensors', UNLINK => 1);

subtest 'read populates namespaced ->hdr and isolates sibling meta' => sub {
    my $meta = { framework => 'pdl', format => 'pt' };
    wsafetensors($path1, {
        weight => float([1, 2, 3]),
        bias   => float([0.5]),
    }, $meta);

    my $loaded = rsafetensors($path1);
    is_deeply($loaded->{weight}->hdr, {
        name   => 'weight',
        format => 'safetensors',
        meta   => $meta,
    }, 'weight ->hdr has name, format, and meta');

    is_deeply($loaded->{bias}->hdr, {
        name   => 'bias',
        format => 'safetensors',
        meta   => $meta,
    }, 'bias ->hdr has name, format, and meta');

    # Zero-payload header matches ->hdr->{meta}
    my $raw_hdr = safetensors_header($path1);
    is_deeply($raw_hdr->{'__metadata__'}, $loaded->{weight}->hdr->{meta},
        'safetensors_header __metadata__ matches ->hdr->{meta}');

    # Sibling isolation: modifying one tensor's meta does not affect the other
    $loaded->{weight}->hdr->{meta}{framework} = 'modified';
    is($loaded->{bias}->hdr->{meta}{framework}, 'pdl',
        'mutating one tensor meta hashref does not affect sibling');
};

subtest 'write harvests ->hdr->{meta} and respects explicit override' => sub {
    my $loaded = rsafetensors($path1);
    wsafetensors($path2, $loaded);

    my $round = rsafetensors($path2);
    is_deeply($round->{weight}->hdr->{meta}, {
        framework => 'pdl',
        format    => 'pt',
    }, 'wsafetensors round-trips ->hdr->{meta} without explicit metadata arg');

    wsafetensors($path3, $loaded, { framework => 'override', extra => 'yes' });
    my $over = rsafetensors($path3);
    is_deeply($over->{weight}->hdr->{meta}, {
        framework => 'override',
        format    => 'pt',
        extra     => 'yes',
    }, 'explicit metadata overrides ->hdr->{meta} and merges extra keys');
};

subtest 'conflict detection and non-scalar validation' => sub {
    my $a = float([1, 2]);
    my $b = float([3, 4]);
    $a->sethdr({ name => 'a', format => 'safetensors', meta => { framework => 'pdl' } });
    $b->sethdr({ name => 'b', format => 'safetensors', meta => { framework => 'torch' } });

    eval { wsafetensors($path3, { a => $a, b => $b }) };
    like($@, qr/Conflicting metadata for key 'framework'/,
        'croaks on conflicting file-level meta values across tensors');

    # Explicit override resolves the conflict cleanly
    ok(wsafetensors($path3, { a => $a, b => $b }, { framework => 'resolved' }),
        'explicit metadata override resolves conflict');

    $a->hdr->{meta}{bad_ref} = [1, 2, 3];
    eval { wsafetensors($path3, { a => $a }) };
    like($@, qr/must be a scalar/, 'croaks on non-scalar metadata reference');
};

done_testing();
