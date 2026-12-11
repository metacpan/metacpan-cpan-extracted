use v5.36;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Steriol::Test qw(read_hex_file);
use Steriol::Decoder;
use Steriol::Dump qw(dump_steriol);

# Random and mutated documents: decoding may refuse them, with a
# "Steriol: " error, but must never die otherwise, warn, or hang.
# STERIOL_FUZZ_COUNT and STERIOL_FUZZ_SEED override the defaults.

my $count = $ENV{STERIOL_FUZZ_COUNT} // 3000;
my $seed  = $ENV{STERIOL_FUZZ_SEED}  // 20261210;
srand($seed);
note("seed $seed, $count documents per kind");

my @seeds = map { read_hex_file($_)->{doc} } sort glob "$FindBin::Bin/data/*.hex";
ok(@seeds, scalar(@seeds) . ' seed documents');

my @interesting = (0x00, 0x01, 0x0f, 0x10, 0x1f, 0x20, 0x21, 0x28, 0x29, 0x2a, 0x2b, 0x2e, 0x2f,
    0x30, 0x32, 0x36, 0x37, 0x3e, 0x3f, 0x40, 0x50, 0x60, 0x7f, 0x80, 0xa8, 0xff);

sub mutate ($doc) {
    my $n = 1 + int rand 3;
    for (1 .. $n) {
        my $len = length $doc;
        my $at  = $len ? 7 + int rand($len > 7 ? $len - 7 : 1) : 0;
        $at = $len if $at > $len;
        my $how = int rand 7;
        if    ($how == 0) { substr($doc, $at, 1) = chr(int rand 256) if $at < $len }
        elsif ($how == 1) { substr($doc, $at, 1) = chr($interesting[ rand @interesting ]) if $at < $len }
        elsif ($how == 2) { substr($doc, $at, 0) = chr(int rand 256) }
        elsif ($how == 3) { substr($doc, $at, 1) = '' if $at < $len }
        elsif ($how == 4) { substr($doc, $at) = '' }
        elsif ($how == 5) { substr($doc, $at, 0) = substr($doc, 7 + int(rand($len > 8 ? $len - 7 : 1)), 1 + int rand 4) }
        else              { vec($doc, 8 * $at + int(rand 8), 1) ^= 1 if $at < $len }
    }
    return $doc;
}

sub random_doc () {
    my $page = rand() < 0.5 ? "\x00" : "\x04";
    my $body = join '', map { chr(rand() < 0.5 ? $interesting[ rand @interesting ] : int rand 256) } 1 .. 1 + int rand 24;
    return "=\xF3tl\x01" . $page . "\x00" . $body;
}

my %stats = (refused => 0, decoded => 0);
my @problems;
my $dec = Steriol::Decoder->new({ max_recursion_depth => 200 });
my @docs = ((map { mutate($seeds[ rand @seeds ]) } 1 .. $count), (map { random_doc() } 1 .. $count));
for my $doc (@docs) {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my ($ok, $err, $dump_err);
    my $timeout = !eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 5;
        $ok = eval { my $v = $dec->decode($doc); 1 };
        $err = $@;
        (undef, $dump_err) = dump_steriol($doc);
        alarm 0;
        1;
    };
    alarm 0;
    my $hex = unpack 'H*', $doc;
    if ($timeout) { push @problems, "hang: $hex"; next }
    push @problems, "warning: @warnings for $hex" if @warnings;
    if ($ok) { $stats{decoded}++ }
    else {
        $stats{refused}++;
        push @problems, "not a Steriol error: $err for $hex" unless $err =~ /\ASteriol: .* at byte offset \d+ at /s;
    }
    push @problems, "dump error not a Steriol error: $dump_err for $hex"
        if defined $dump_err && $dump_err !~ /\ASteriol: .* at byte offset \d+/s;
    push @problems, "dump accepts what decode refuses: $hex" if !$ok && !defined $dump_err
        && $err !~ /duplicate hash key|weak reference|REFP|ALIAS|COPY|OBJECTV|THAW|frozen|regexp|v-string|RATIONAL|tracked|not a reference|not after REFN|lowest terms|denominator|numerator|degree|exponent|argument|STATE|type name|class name|NaN|infinities|max_|nesting|no references|key is not|declaration|LONG_DOUBLE|NEG_VARINT|string|WEAKEN/i;
}
note("decoded $stats{decoded}, refused $stats{refused}");
is(scalar @problems, 0, 'no problems in ' . scalar(@docs) . ' documents') or diag join "\n", @problems[ 0 .. ($#problems < 9 ? $#problems : 9) ];
ok($stats{decoded} > 0 && $stats{refused} > 0, 'both outcomes occur');

done_testing;
