use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;

my $compiler = Fixture::compiler_or_skip();

my $perl = "#include \"EXTERN.h\"\n#include \"perl.h\"\nint main(void) { return 0; }\n";

sub found {
    my (%probe) = @_;
    return Fixture::probe({ name => 'p', code => $perl, depth => 'compile', %probe },
        compiler => $compiler)->{answers}{p}{found};
}

ok(!found(), 'a source that includes perl.h does not compile with the compiler alone');
ok(!found(as => 'c'), 'which is what c means');
ok(found(as => 'perl'), "and compiles with perl's flags and its CORE directory");

ok(found(as => 'perl', depth => 'link'), "and links with perl's own link flags and libraries");
is($compiler->perl_libs, join(' ', grep { length } $Config::Config{ldflags}, $Config::Config{perllibs}),
    "which are perl's ldflags and perllibs, and not its libs");

like($compiler->core_flag, qr/\A(?:-I|-iwithsysroot )".*CORE"\z/, 'the CORE flag is -I or -iwithsysroot');
if (-f "$Config::Config{archlibexp}/CORE/perl.h") {
    ok(found(as => 'perl', depth => 'link'), "and links with perl's own link flags and libraries");
is($compiler->perl_libs, join(' ', grep { length } $Config::Config{ldflags}, $Config::Config{perllibs}),
    "which are perl's ldflags and perllibs, and not its libs");

like($compiler->core_flag, qr/\A-I/, '-I where perl.h is on disk there');
}
else {
    ok(found(as => 'perl', depth => 'link'), "and links with perl's own link flags and libraries");
is($compiler->perl_libs, join(' ', grep { length } $Config::Config{ldflags}, $Config::Config{perllibs}),
    "which are perl's ldflags and perllibs, and not its libs");

like($compiler->core_flag, qr/\A-iwithsysroot /, '-iwithsysroot where it is not');
}

done_testing;
