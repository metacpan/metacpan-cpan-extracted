use 5.020;
use strict;
use warnings;
use Test::More;
use File::Path ();
use File::Spec ();
use File::Temp ();
use Devel::XSCover::Build ();

my $dir = File::Temp->newdir;
my @sources = qw(Foo.xs xs/a.xs src/b.c include/c.h lib/Foo/Bar.xs src/d.cpp include/e.hpp);
my @others  = qw(lib/Foo.pm README blib/arch/x.c cover_db/y.c .git/z.h Foo.o Foo.c.gcov Foo.c lib/Foo/Bar.c);
for my $rel (@sources, @others) {
    my $path = File::Spec->catfile($dir, $rel);
    my ($vol, $d) = File::Spec->splitpath($path);
    File::Path::make_path(File::Spec->catpath($vol, $d, ''));
    open my $fh, '>', $path or die "$path: $!";
    print $fh "x\n";
    close $fh;
    utime 1000000000, 1000000000, $path;
}

my $out = '';
my @touched;
{
    open my $fh, '>', \$out or die;
    my $old = select $fh;
    @touched = Devel::XSCover::Build->new(dir => "$dir")->touch;
    select $old;
}
is(scalar @touched, scalar @sources, 'every source touched, nothing else, not the C beside an XS');
like($out, qr/touched 7 source files/, 'the count is said');
for my $rel (@sources) {
    cmp_ok((stat File::Spec->catfile($dir, $rel))[9], '>', 1000000000, "$rel is newer");
}
for my $rel (@others) {
    is((stat File::Spec->catfile($dir, $rel))[9], 1000000000, "$rel untouched");
}

utime 1000000000, 1000000000, File::Spec->catfile($dir, 'Foo.xs');
Devel::XSCover::Build->new(dir => "$dir", dry => 1, silent => 1)->touch;
is((stat File::Spec->catfile($dir, 'Foo.xs'))[9], 1000000000, 'a dry touch changes nothing');

my $parent = File::Temp->newdir;
my $named  = File::Spec->catdir($parent, 'blib');
mkdir $named or die "$named: $!";
my $only = File::Spec->catfile($named, 'Foo.xs');
open my $fh, '>', $only or die "$only: $!";
print $fh "x\n";
close $fh;
utime 1000000000, 1000000000, $only;
$out = '';
{
    open my $fh, '>', \$out or die;
    my $old = select $fh;
    @touched = Devel::XSCover::Build->new(dir => $named)->touch;
    select $old;
}
sub slashes { my @p = @_; s{\\}{/}g for @p; return \@p }
is_deeply(slashes(@touched), slashes($only), 'a distribution directory named like a skipped one is still walked');
like($out, qr/^xs_cover: touched 1 source file$/m, 'one file is said in the singular');
{
    local $^O = 'MSWin32';
    is_deeply(slashes(Devel::XSCover::Build->new(dir => $named, silent => 1)->touch), slashes($only), 'and on Windows too, whether File::Find spells the directory with slashes or keeps the backslashes');
}

{
    require Time::HiRes;
    my $object = File::Spec->catfile($named, 'Foo.o');
    Time::HiRes::sleep(0.3 - (Time::HiRes::time() - int Time::HiRes::time())) if Time::HiRes::time() - int Time::HiRes::time() < 0.3;
    open my $fh, '>', $object or die "$object: $!";
    print $fh "x\n";
    close $fh;
    Devel::XSCover::Build->new(dir => $named, silent => 1)->touch;
    cmp_ok((Time::HiRes::stat($only))[9], '>=', (Time::HiRes::stat($object))[9], 'a source touched after an object was written in the same second is no older than it');
}

done_testing;
