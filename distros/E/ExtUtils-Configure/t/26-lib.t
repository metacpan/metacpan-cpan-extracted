use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

my $compiler = Fixture::compiler_or_skip();
plan skip_all => 'a shell script stands in for pkg-config' if $^O eq 'MSWin32';

my $prefix = Fixture::dist(
    'include/eucdemo.h' => "int eucdemo_answer(void);\n",
    'src/eucdemo.c'     => "int eucdemo_answer(void) { return 42; }\n",
);
mkdir "$prefix/lib" or die $!;
my $ar = $Config{ar} || 'ar';
my $built = system(qq{$Config{cc} -c "$prefix/src/eucdemo.c" -o "$prefix/src/eucdemo.o" 2>/dev/null}) == 0
    && system(qq{$ar rcs "$prefix/lib/libeucdemo.a" "$prefix/src/eucdemo.o" 2>/dev/null}) == 0;
plan skip_all => 'no static library could be made here' unless $built;

my $uses = "#include <eucdemo.h>\nint main(void) { return eucdemo_answer() == 42 ? 0 : 1; }\n";

sub stub {
    my ($name, $cflags, $libs) = @_;
    my $path = Fixture::write_file("$prefix/$name", <<"SH");
#!/bin/sh
case "\$1" in
  --exists) [ "\$2" = eucdemo ] && exit 0; exit 1 ;;
  --cflags) echo "$cflags" ;;
  --libs)   echo "$libs" ;;
esac
SH
    chmod 0755, $path or die $!;
    return $path;
}

my $right = stub('pc-right', "-I$prefix/include", "-L$prefix/lib -leucdemo");
my $wrong = stub('pc-wrong', '', '-leuc_known_to_nobody');
my $none  = "$prefix/pc-not-installed";

sub ask {
    my ($pkg_config, %probe) = @_;
    return Fixture::probe({ name => 'demo', lib => 'eucdemo', code => $uses, depth => 'run', %probe },
        compiler => $compiler, env => { PKG_CONFIG => $pkg_config })->{answers}{demo};
}

{
    my $answer = ask($right, libs => '-leucdemo', prefixes => []);
    ok($answer->{found}, 'pkg-config knows it and the source builds and runs');
    is($answer->{place}, 'pkg-config', 'the place is pkg-config');
    is($answer->{cflags}, "-I$prefix/include", 'its cflags');
    is($answer->{libs}, "-L$prefix/lib -leucdemo", 'its libs');
}

{
    my $answer = ask($wrong, libs => '-leucdemo', prefixes => []);
    ok(!$answer->{found}, 'pkg-config knows a library the linker does not, and nowhere else has it: no');
}

{
    my $answer = ask($wrong, libs => '-leucdemo', prefixes => [ "$prefix/nowhere", $prefix ]);
    ok($answer->{found}, 'that place is passed over and a prefix has it');
    is($answer->{place}, $prefix, 'the place is the prefix');
    is($answer->{cflags}, "-I$prefix/include", 'its -I');
    is($answer->{libs}, "-L$prefix/lib -leucdemo", 'its -L and the library');
}

{
    my $answer = ask($none, libs => "-L$prefix/lib -leucdemo", cflags => "-I$prefix/include", prefixes => []);
    ok($answer->{found}, 'no pkg-config at all, and the bare line links');
    is($answer->{place}, 'bare', 'the place is bare');
}

ok(!ask($none, libs => '-leucdemo', prefixes => [])->{found}, 'no pkg-config, no prefix, a bare line that does not link: no');
ok(!ask($none, prefixes => [$prefix])->{found}, 'with no libs there is no bare line and no prefix to try');

{
    my $answer = ask($right, code => undef, depth => 'link');
    ok($answer->{found}, 'with no source an empty program is linked against it');
}

{
    my $answer = Fixture::probe(
        { name => 'demo', lib => 'eucdemo', libs => '-leucdemo', code => $uses, prefixes => [ "$prefix/%s", $prefix ] },
        compiler => $compiler, env => { PKG_CONFIG => $none },
    )->{answers}{demo};
    is($answer->{place}, $prefix, 'a prefix with %s is tried with each name, and passed over where it has no include');
}

my $dir = Fixture::dist('lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'));
Fixture::in_dir($dir, sub {
    local $ENV{PKG_CONFIG} = $none;
    my ($said, $args) = Fixture::quietly(sub {
        ExtUtils::Configure::arguments(
            NAME   => 'Some::Dist',
            INC    => '-Iinclude',
            probes => [
                { name => 'demo', lib => 'eucdemo', libs => '-leucdemo', code => $uses,
                  prefixes => [$prefix], define => 'HAVE_DEMO' },
            ],
        );
    });
    is($args->{INC}, "-Iinclude -I$prefix/include", "the prefix's -I reaches INC after the file's own");
    is_deeply($args->{LIBS}, ["-L$prefix/lib -leucdemo"], 'and its -L and library reach LIBS');
    is($args->{DEFINE}, '-DHAVE_DEMO', 'and the name is set');
    like($said, qr/probe demo \.+ yes \(\Q$prefix\E\)/, 'the screen names the place');
});

done_testing;
