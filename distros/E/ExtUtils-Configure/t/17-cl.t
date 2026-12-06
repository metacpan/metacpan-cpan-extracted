use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure::Compiler ();

my (@commands, $say, $status);
my $runner = sub {
    my ($command) = @_;
    push @commands, $command;
    for my $made ($command =~ /-F[oe]"([^"]+)"/g, $command =~ /-out:"([^"]+)"/g) {
        Fixture::write_file($made, 'made');
    }
    return ($status, $say);
};

sub cl {
    @commands = ();
    ($say, $status) = ('', 0);
    return ExtUtils::Configure::Compiler->new(
        config => { %Config, cc => 'cl', ld => 'link', _o => '.obj', _exe => '.exe', dlext => 'dll',
                    lddlflags => '-dll', cccdlflags => '' },
        runner => $runner,
    );
}

{
    my $compiler = cl();
    ok($compiler->is_cl, 'cl is known by its name');
    ok($compiler->compile('p', 'x')->{ok}, 'a compile passes');
    like($commands[0], qr/\Acl -c ".*p\.c" -Fo".*p\.obj"\z/, 'and names its object with -Fo');
    unlike($commands[0], qr/ -o /, 'and not with -o');
}

{
    my $compiler = cl();
    ok($compiler->link('p', 'x', libs => 'ws2_32.lib')->{ok}, 'a link passes');
    like($commands[0], qr/\Acl ".*p\.c" -Fe".*p\.exe" -Fo".*p\.obj" ws2_32\.lib\z/,
        'and names its program with -Fe');
}

{
    my $compiler = cl();
    ok($compiler->shared('p', 'x')->{ok}, 'a shared object passes');
    like($commands[1], qr/\Alink -dll ".*p\.obj" -out:".*p\.dll"\z/, 'and is named with -out:');
}

for my $code (qw(D9002 C4013)) {
    my $compiler = cl();
    $say = "cl : Command line warning $code : ignoring unknown option '-O3'\n";
    ok(!$compiler->compile('p', 'x')->{ok}, "output holding $code is a failure at status 0");
}

{
    my $compiler = cl();
    $say = "warning C4100: unreferenced formal parameter\n";
    ok($compiler->compile('p', 'x')->{ok}, 'another warning is not');
}

for my $name ('cl.exe', 'C:\\VC\\bin\\cl.exe', 'CL') {
    ok(ExtUtils::Configure::Compiler->new(config => { cc => $name })->is_cl, "'$name' is cl");
}
for my $name ('cc', 'gcc', 'clang', 'cc -m32', 'x86_64-w64-mingw32-gcc.exe', 'clang-cl-not') {
    ok(!ExtUtils::Configure::Compiler->new(config => { cc => $name })->is_cl, "'$name' is not");
}

{
    my $compiler = ExtUtils::Configure::Compiler->new(config => { %Config, cc => 'gcc' }, runner => $runner);
    @commands = ();
    ($say, $status) = ("warning D9002 in a file name\n", 0);
    $compiler->compile('p', 'x');
    like($commands[0], qr/ -o ".*p\Q$Config{_o}\E"\z/, 'another compiler names its object with -o');
}

{
    my $compiler = cl();
    my $got = Fixture::probe(
        [
            { name => 'f', flag => '-flto' },
            { name => 'm', flag => '-msse2' },
            { name => 'w', flag => '-Wno-thing' },
            { name => 'o', flag => '-nologo' },
        ],
        compiler => $compiler,
    );
    ok(!$got->{answers}{$_}{found}, "a flag probe for -$_... answers no under cl") for qw(f m w);
    is(scalar @commands, 1, 'and only the fourth is run');
    ok($got->{answers}{o}{found}, 'which answers yes');
}

done_testing;
