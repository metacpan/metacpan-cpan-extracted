use strict;
use warnings;
use Test::More;
use Path::Tiny;
use lib "lib", "t/lib";

# bin/dkim2verify -- the standalone verifier CLI, the counterpart of
# bin/dkim2sign and of the python/go/c dkim2verify tools. Exit status is the
# machine-readable verdict: 0 pass, 1 anything else permanent, 75 (EX_TEMPFAIL)
# temperror.

my $good = path('tests/expected/chain-hop2-mailing-list.eml');

sub run_cli {
    my ($input, @args) = @_;
    my @cmd = ($^X, '-Ilib', 'bin/dkim2verify', @args);
    my $out;
    if (ref $input) {           # scalar ref: feed on stdin
        my $tmp = Path::Tiny->tempfile; $tmp->spew_raw($$input);
        my $cmd = join(' ', map { quotemeta } @cmd, '-') . " < " . quotemeta("$tmp");
        $out = `$cmd`;
    } else {
        push @cmd, $input;
        open my $fh, '-|', @cmd or die "cannot run: $!";
        $out = do { local $/; <$fh> };
        close $fh;
    }
    return ($? >> 8, $out // '');
}

{
    my ($rc, $out) = run_cli("$good", '--dns-json', 't/data/dns.json', '--ignore-timestamps');
    is($rc, 0, 'a good two-hop chain exits 0');
    like($out, qr/^pass\b/, '  ... and prints the result');
}

{
    (my $text = $good->slurp_raw) =~ s/^Subject: /Subject: tampered /m;
    my $tmp = Path::Tiny->tempfile; $tmp->spew_raw($text);
    my ($rc, $out) = run_cli("$tmp", '--dns-json', 't/data/dns.json', '--ignore-timestamps');
    is($rc, 1, 'a tampered message exits 1');
    like($out, qr/^fail\b/, '  ... and says fail');
}

{
    my $text = $good->slurp_raw;
    my ($rc, $out) = run_cli(\$text, '--dns-json', 't/data/dns.json', '--ignore-timestamps');
    is($rc, 0, 'the message can come on stdin');
}

{
    my ($rc, $out) = run_cli("$good", '--dns-json', 't/data/dns.json');
    is($rc, 1, 'without --ignore-timestamps a 2026 fixture is stale');
    like($out, qr/timestamp|expired|old/i, '  ... for that reason');
}

{
    my ($rc, $out) = run_cli(\"Subject: x\r\n\r\nbody\r\n", '--dns-json', 't/data/dns.json');
    is($rc, 1, 'an unsigned message exits 1');
    like($out, qr/^none\b/, '  ... and says none');
}

# localpass (a chain that verifies over a Null Recipe) is not exit 0 unless
# the caller asks for it.
{
    require Mail::DKIM2;
    require DKIM2TestKeys;
    my $eol = "\r\n";
    my $sign = sub {
        my ($msg, $dom, $mf, $rt) = @_;
        my $s = Mail::DKIM2::Signer->new(Domain => $dom, Selector => 'sel1',
            Key => DKIM2TestKeys::private_key($dom, 'sel1'),
            MailFrom => $mf, RcptTo => [$rt])->load($msg);
        return $s->as_string . $eol . $msg;
    };
    my $plain = "From: a\@test1.dkim2.com$eol" . "Subject: x$eol$eol" . "body$eol";
    my $one = $sign->("Message-Instance: "
        . Mail::DKIM2::MessageInstance->calculate($plain)->as_string . $eol . $plain,
        'test1.dkim2.com', '<a@test1.dkim2.com>', '<list@test2.dkim2.com>');
    my $mod = $one . "footer$eol";
    my $mi2 = Mail::DKIM2::MessageInstance->calculate($mod, $one);
    $mi2->set_null_body_recipe;
    my $two = $sign->("Message-Instance: " . $mi2->as_string . $eol . $mod,
        'test2.dkim2.com', '<list@test2.dkim2.com>', '<u@test3.dkim2.com>');
    my ($rc, $out) = run_cli(\$two, '--dns-json', 't/data/dns.json');
    like($out, qr/^permerror \(PERMERROR: Message-Instance m=2 has a null recipe\)/,
        'a Null Recipe is a permerror');
    is($rc, 1, '  ... and exits 1');
    ($rc, $out) = run_cli(\$two, '--dns-json', 't/data/dns.json', '--accept-localpass', 'test2.dkim2.com');
    like($out, qr/^localpass \(Message-Instance m=2 has a null recipe\)/,
        '--accept-localpass naming the domain that set it: localpass');
    is($rc, 0, '  ... and exits 0');
    ($rc, $out) = run_cli(\$two, '--dns-json', 't/data/dns.json', '--accept-localpass', 'test1.dkim2.com');
    like($out, qr/^permerror /, '--accept-localpass naming another: permerror');
    is($rc, 1, '  ... and exits 1');
}

done_testing;
