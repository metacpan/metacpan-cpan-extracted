use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use Encode     qw(decode_utf8);
use File::Temp qw(tempdir);

# The command `precure` (#46): Acme::PrettyCure::CLI, which script/precure runs. Nothing goes out to
# the network: the image is of a mock.

use Acme::PrettyCure;
use Acme::PrettyCure::CLI;

# Runs the command, and gives its status and what it printed, without the colors.
sub precure (@argv) {
    my %cli = ref $argv[0] eq 'HASH' ? (shift @argv)->%* : ();
    my ($out, $err) = ('', '');
    my $status;
    {
        open my $o, '>', \$out or die $!;
        open my $e, '>', \$err or die $!;
        local *STDOUT = $o;
        local *STDERR = $e;
        $status = Acme::PrettyCure::CLI->new(%cli)->run(@argv);
    }
    s/\e\[[0-9;]*m//g for $out, $err;
    return ($status, decode_utf8($out), decode_utf8($err));
}

subtest help => sub {
    my ($status, $out) = precure();
    is($status, 0, 'without a command: help');
    like($out, qr/\AUsage: precure/, 'the usage');
    like($out, qr/^  $_\b/m, "with $_") for qw(now works girls transform move allstar image help);
    is([ precure('--help') ]->[1], $out, '--help');
    like([ precure('--version') ]->[1],
        qr/\Aprecure \(Acme::PrettyCure\) \Q$Acme::PrettyCure::VERSION\E\n\z/, '--version');
};

subtest girls => sub {
    my ($status, $out) = precure(qw(girls Smile));
    is($status, 0, 'girls Smile');
    is(
        [ split /\n/, $out ],
        [ map { join "\t", $_->human_name, $_->precure_name } Acme::PrettyCure->girls('Smile') ],
        'her name and her name as Pretty Cure, a girl a line'
    );
    like([ precure('girls') ]->[1], qr/\A美墨なぎさ\tキュアブラック\n/, 'First, without a team');
    is(
        [ precure(qw(--lang en girls)) ]->[1],
        "Nagisa Misumi\tCure Black\nHonoka Yukishiro\tCure White\n",
        '--lang en'
    );
    is(Acme::PrettyCure->lang, 'ja', 'and Japanese after it');
};

subtest now => sub {
    my ($status, $out) = precure(qw(now --on 2010-03-01));
    is($status, 0, 'now --on');
    like($out, qr/\A花咲つぼみ\tキュアブロッサム\n/, 'HeartCatch on 2010-03-01');
    is([ precure(qw(now --on 2010/03/01)) ]->[0], 2, 'a day not of YYYY-MM-DD');
};

subtest works => sub {
    my ($status, $out) = precure('works');
    my @lines = split /\n/, $out;
    is($lines[0], "First\tふたりはプリキュア", 'the first series');
    my @series = Acme::PrettyCure->tv_series;
    is(scalar @lines, scalar @series, 'each series');
};

subtest transform => sub {
    my ($status, $out) = precure(qw(transform First));
    is($status, 0, 'transform First');
    like($out, qr/\A光の使者、キュアブラック!\n光の使者、キュアホワイト!\nふたりはプリキュア!\n/, 'what they say');

    ($status, $out) = precure(qw(move First));
    is($status, 0, 'move First');
    like($out, qr/ふたりはプリキュア!\n.*ブラックサンダー!\n/s, 'they transform, and do the move');

    ($status, $out) = precure('allstar');
    is($status, 0, 'allstar');
    like($out, qr/\A光の使者、キュアブラック!\n/, 'from First');
};

subtest errors => sub {
    my ($status, $out, $err) = precure('fly');
    is($status, 2, 'an unknown command');
    like($err, qr/\Aprecure: unknown command: fly\nUsage: precure/, 'with the usage, to STDERR');
    is($out, '', 'nothing to STDOUT');

    ($status, $out, $err) = precure(qw(girls Nope));
    is($status, 1,                                           'an unknown team');
    is($err,    "precure: can't find Nope at pretty cure\n", 'without the place in the code');

    is([ precure(qw(girls First extra)) ]->[0], 2, 'an argument too many');
    is([ precure(qw(girls 0)) ]->[0],           1, 'a team of 0: not First');
    is([ precure('--bogus') ]->[0],             2, 'an unknown option');
    is([ precure(qw(--lang fr girls)) ]->[0],   2, 'a language that is not there');
    is([ precure(qw(girls --lang en)) ]->[0],   2, 'an option after girls: not the name of a team');
    is([ precure('image') ]->[0],               2, 'image without a girl');
    is([ precure(qw(image Nope)) ]->[0],        1, 'image of a girl who is not there');
    is([ precure(qw(image CureBlack --protocol bogus)) ]->[0], 2, 'a protocol that is not there');
    is([ precure(qw(image CureBlack --width 0)) ]->[0],        2, 'a width of no cells');
    is([ precure(qw(now --on 2026-99-99)) ]->[0],              2, 'a day that is not there');
    is([ precure(qw(now --on 2010-02-30)) ]->[0],              2, 'nor 30 February');
    is([ precure(qw(now --on 2000-01-01)) ]->[0],              1, 'a day before the first series');

    ($status, $out) = precure(qw(--help girls));
    is($status, 0, '--help, with a command after it');
    like($out, qr/\AUsage: precure/, 'the usage');
};

subtest image => sub {
    skip_all 'Imager is not loaded here (ACME_PRETTYCURE_SKIP_IMAGER)'
        if $ENV{ACME_PRETTYCURE_SKIP_IMAGER};
    require Imager;

# An image of 2x2 pixels, as the official site would give it. PNM, which Imager reads and writes
# without a library: PNG needs libpng, which is not everywhere the tests run (the job of publish.yml
# that tests before the upload has none). Imager reads it by its bytes, whatever the URL says.
    my $img = Imager->new(xsize => 2, ysize => 2, channels => 3);
    $img->box(filled => 1, color => Imager::Color->new(255, 0, 0));
    $img->write(data => \my $pnm, type => 'pnm') or die $img->errstr;

    package MockHTTP {
        sub new ($class, $content) { bless { content => $content }, $class }

        sub get ($self, $url) {
            { success => 1, status => 200, reason => 'OK', content => $self->{content} }
        }
    }

    my ($status, $out) =
        precure({ http => MockHTTP->new($pnm), cache_dir => tempdir(CLEANUP => 1) },
        qw(image CureBlack --protocol halfblock --width 2));
    is($status, 0, 'image CureBlack');
    like($out, qr/▀/, 'in half blocks');
};

done_testing;
