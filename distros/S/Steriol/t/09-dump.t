use v5.36;
use Test::More;
use FindBin;
use File::Spec;
use Steriol::Dump qw(dump_steriol);
use Steriol::Encoder;

my $doc = Steriol::Encoder->new->encode([ 1, 'abc' ]);
my $want = <<'END';
000000  3d f3 74 6c                MAGIC =\xF3tl
000004  01                         VERSION-TYPE version 1, type 0 (raw)
000005  00                         PAGE 0x00 perl
000006  00                         HEADER-SUFFIX-SIZE 0
        -- body
000007  42                         ARRAYREF_2
000008  01                           POS_1  1
000009  63 61 62 63                  SHORT_BINARY_3  "abc"
END
is(scalar dump_steriol($doc), $want, 'the dump of [1, "abc"]');

my $shared = do { my $s = [1]; [ $s, $s ] };
my $text = dump_steriol(Steriol::Encoder->new->encode($shared));
like($text, qr/ARRAY\+T \@3  1 entries/, 'a tracked item shows its offset');
like($text, qr/REFP  to \@3/, 'REFP shows its target');

my $hdr = dump_steriol(Steriol::Encoder->new->encode(1, 'meta'));
like($hdr, qr/OPT-SUFFIX 0x01 \(user metadata follows\)\n\s+-- header body\n.*"meta"/s, 'header body');

my $rud1 = dump_steriol(Steriol::Encoder->new({ plugin => 'rud1' })->encode(0.5));
like($rud1, qr/PAGE 0x04 rud1.*TYPED.*"f64".*RATIONAL/s, 'rud1 page names');

my ($bad, $err) = dump_steriol("=\xF3tl\x01\x00\x00\x42\x01");
like($bad, qr/ARRAYREF_2\n.*POS_1  1\nerror: Steriol: truncated document at byte offset 9\n\z/, 'dump up to the error');
like($err, qr/\ASteriol: truncated document at byte offset 9/, 'the error');
eval { dump_steriol("nope", croak => 1) };
like($@, qr/\ASteriol: not a Steriol document \(bad magic\) at byte offset 0/, 'croak => 1');

# the script
my $script = File::Spec->catfile($FindBin::Bin, File::Spec->updir, 'script', 'steriol_dump');
my $hexfile = File::Spec->catfile($FindBin::Bin, 'data', 'perl_shared.hex');
my @inc = map { "-I$_" } grep { !ref } @INC;
my $out = qx{"$^X" @inc "$script" --hex "$hexfile"};
is($?, 0, 'steriol_dump exits 0');
like($out, qr/REFP  to \@3/, 'steriol_dump --hex output');
my $badfile = File::Spec->catfile($FindBin::Bin, 'data', 'perl_cycle.hex');
open my $fh, '<', $badfile or die $!;
my $hex = do { local $/; <$fh> } =~ s/#[^\n]*\n//gr =~ s/\s+//gr;
my $cut = substr($hex, 0, -2);
my $out2 = qx{echo $cut | "$^X" @inc "$script" --hex};
is($? >> 8, 1, 'steriol_dump exits 1 on a malformed document');
like($out2, qr/^error: Steriol: /m, 'and says why');

done_testing;
