use v5.14;
use warnings;
use utf8;
use Test::More 0.98;
use lib 't/lib';
use TestUtil;
use Encode ();
use File::Spec;
use Config;

binmode Test::More->builder->$_, ':utf8' for qw(output failure_output todo_output);

# Run perldoc through Pod::Perldoc, not a perldoc script on PATH.
plan skip_all => 'Pod::Perldoc not available'
    unless eval { require Pod::Perldoc; 1 };

local $ENV{MANWIDTH} = 40;
local $ENV{PAGER} = 'cat';
local $ENV{PERLDOC} = '';
local $ENV{PERL5LIB} = join $Config{path_sep}, File::Spec->rel2abs('lib'),
    grep { defined && length } $ENV{PERL5LIB};

my @cmd = ($^X, '-MPod::Perldoc', '-e', 'exit(Pod::Perldoc->run())',
           '--', '-o', 'fancy', '-T', 't/data/ja.pod');
open my $fh, '-|', @cmd or die "@cmd: $!";
my $out = do { local $/; <$fh> };
close $fh;
$out = Encode::decode('UTF-8', $out);

like plain($out), qr/^名前/m, 'heading is shown';
(my $text = $out) =~ s/^ +(?:\e\[[^m]*m)?(?:\e\[K)? *# 整形済みの段落.*//ms;
for (split /\n/, $text) {
    ok vwidth($_) <= 40 + 4, "within MANWIDTH + runin: " . plain($_);
}
like plain($out), qr/^ {4}テスト - 日本語の POD を表示幅で折り$/m,
    'folded at MANWIDTH by Pod::Text::Fancy';

done_testing;
