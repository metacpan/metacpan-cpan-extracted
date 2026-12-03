use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use File::Copy ();
use File::Spec;
use File::Temp ();
use Test::More;

use Vips::Image;
use VipsTest;

# Every ```perl block of README.md must run: each one on its own, in a
# temporary directory with photo.jpg, with use Vips::Image and
# use Vips::Const qw(:all) in effect, and without warnings.

VipsTest::needs('.jpg', '.png');

my $readme = File::Spec->catfile($Bin, '..', 'README.md');
plan skip_all => 'README.md not found' unless -f $readme;

my $text = do { open my $f, '<:encoding(UTF-8)', $readme or die "$readme: $!"; local $/; <$f> };
my @blocks;
while ($text =~ /^```perl\n(.*?)^```\n/msg) {
    my ($code, $before) = ($1, substr($text, 0, $-[0]));
    my $line = 1 + ($before =~ tr/\n//);
    push @blocks, [ $line, $code ];
}
ok(@blocks >= 10, 'README.md has perl examples') or diag(scalar @blocks);

use Cwd ();
my $cwd = Cwd::getcwd();
my $dir = File::Temp->newdir;
File::Copy::copy(VipsTest::input_file(), "$dir/photo.jpg") or die "copy: $!";
chdir $dir or die "chdir $dir: $!";

for my $block (@blocks) {
    my ($line, $code) = @$block;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $output = '';
    my $ok = do {
        open my $out, '>', \$output or die;
        my $old = select $out;
        my $ok = eval "package README::Example$line;\n"
            . "use strict; use warnings; use Vips::Image; use Vips::Const qw(:all);\n"
            . "#line " . ($line + 1) . " README.md\n"
            . "{\n$code\n}\n1;";
        select $old;
        $ok;
    };
    ok($ok && !@warnings, "README.md example at line $line runs cleanly")
        or diag($@ || '', @warnings);
}

chdir $cwd;
done_testing();
