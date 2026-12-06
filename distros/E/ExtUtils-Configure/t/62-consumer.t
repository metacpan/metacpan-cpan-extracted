use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();
use ExtUtils::Configure::Provider ();

my $stem = defined &DynaLoader::mod2fname ? DynaLoader::mod2fname([ 'auto', 'Link', 'Thing' ]) : 'Thing';

sub prefix {
    my (@libraries) = @_;
    my $prefix = Fixture::dist();
    Fixture::installed_record($prefix, 'Link::Thing', headers => ['link.h'], link => 1);
    Fixture::installed_record($prefix, 'Table::Thing', headers => ['table.h']);
    Fixture::write_file("$prefix/auto/Link/Thing/$_", '') for @libraries;
    return $prefix;
}

sub args {
    my ($os, $prefix, @more) = @_;
    local $ExtUtils::Configure::OS = $os;
    local $ExtUtils::Configure::CONFIG = { %Config, dlext => 'xs.dll', _a => '.a' };
    local @INC = ($prefix, @INC);
    my $dir = Fixture::dist('lib/Cons/Thing.pm' => Fixture::module('Cons::Thing', '0.01'));
    return Fixture::in_dir($dir, sub {
        return ExtUtils::Configure::arguments(NAME => 'Cons::Thing', uses => [ 'Link::Thing', 'Table::Thing' ], @more);
    });
}

my @every = ("lib$stem.dll.a", "$stem.lib", "$stem.xs.dll", "$stem.a", "$stem.dll");

for my $os (qw(linux freebsd openbsd netbsd dragonfly)) {
    my $args = args($os, prefix(@every));
    is($args->{dynamic_lib}{OTHERLDFLAGS}, '-Wl,--allow-shlib-undefined', "$os: --allow-shlib-undefined");
    ok(!exists $args->{LDFROM}, "$os: and no library is linked");
}

{
    my $args = args('linux', prefix(), dynamic_lib => { OTHERLDFLAGS => '-mine', INST_DYNAMIC_DEP => 'x' });
    is($args->{dynamic_lib}{OTHERLDFLAGS}, '-mine -Wl,--allow-shlib-undefined', 'an OTHERLDFLAGS the file gave is kept and comes first');
    is($args->{dynamic_lib}{INST_DYNAMIC_DEP}, 'x', 'with the other keys of dynamic_lib');
}

{
    my $args = args('darwin', prefix(@every));
    ok(!exists $args->{dynamic_lib}, 'darwin: nothing');
    ok(!exists $args->{LDFROM}, 'darwin: and no library');
}

{
    my $prefix = prefix(@every);
    is(Fixture::slashed(args('MSWin32', $prefix)->{LDFROM}), "\$(OBJECT) $prefix/auto/Link/Thing/lib$stem.dll.a",
        "MSWin32: the provider's library after \$(OBJECT), and lib<stem>.dll.a is taken first");
    is(Fixture::slashed(args('MSWin32', $prefix, LDFROM => '$(OBJECT) mine.a')->{LDFROM}), "\$(OBJECT) mine.a $prefix/auto/Link/Thing/lib$stem.dll.a",
        'after an LDFROM the file gave');
}
for my $case ([ "$stem.lib", "$stem.xs.dll", "$stem.a" ], [ "$stem.xs.dll", "$stem.a" ], [ "$stem.a" ]) {
    my $prefix = prefix(@$case);
    is(Fixture::slashed(args('MSWin32', $prefix)->{LDFROM}), "\$(OBJECT) $prefix/auto/Link/Thing/$case->[0]", "MSWin32: then $case->[0]");
}

for my $os (qw(cygwin msys)) {
    my $prefix = prefix(@every);
    is(Fixture::slashed(args($os, $prefix)->{LDFROM}), "\$(OBJECT) $prefix/auto/Link/Thing/$stem.dll", "$os: the provider's .dll");
}

{
    my $prefix = prefix(@every);
    is(Fixture::slashed(args('android', $prefix)->{LDFROM}), "\$(OBJECT) $prefix/auto/Link/Thing/$stem.xs.dll", "android: the provider's shared object");
}

{
    my $spaced = Fixture::dist();
    mkdir "$spaced/with space" or die $!;
    Fixture::installed_record("$spaced/with space", 'Link::Thing', link => 1);
    Fixture::installed_record("$spaced/with space", 'Table::Thing');
    Fixture::write_file("$spaced/with space/auto/Link/Thing/$stem.dll", '');
    is(Fixture::slashed(args('cygwin', "$spaced/with space")->{LDFROM}), qq{\$(OBJECT) "$spaced/with space/auto/Link/Thing/$stem.dll"},
        'a library under a directory with a space is quoted');
}

{
    my $root = Fixture::dist(
        'Link-Thing/include/link.h'                 => "\n",
        'Link-Thing/lib/Link/Thing.pm'              => Fixture::module('Link::Thing', '2'),
        'Link-Thing/Install/Configure.txt'          => "ExtUtils::Configure 1\nname Link::Thing\nversion 2\nlink 1\nlibs \n",
        "Link-Thing/blib/arch/auto/Link/Thing/$stem.dll" => '',
        'Cons-Thing/lib/Cons/Thing.pm'              => Fixture::module('Cons::Thing', '0.01'),
    );
    local $ExtUtils::Configure::OS = 'cygwin';
    my $args = Fixture::in_dir("$root/Cons-Thing", sub {
        return ExtUtils::Configure::arguments(NAME => 'Cons::Thing', uses => ['Link::Thing']);
    });
    is(Fixture::slashed($args->{LDFROM}), "\$(OBJECT) $root/Link-Thing/blib/arch/auto/Link/Thing/$stem.dll",
        "a sibling's library is taken from its blib, and its record says whether to link");
}

{
    my $prefix = prefix(@every);
    local $ExtUtils::Configure::OS = 'cygwin';
    local @INC = ($prefix, @INC);
    my %flags = ExtUtils::Configure->flags('Link::Thing');
    is(Fixture::slashed($flags{LDFROM}), "\$(OBJECT) $prefix/auto/Link/Thing/$stem.dll", 'flags gives LDFROM where a library is linked');
    is_deeply([ map { Fixture::slashed($_) } @{ $flags{link} } ], ["$prefix/auto/Link/Thing/$stem.dll"], 'and the library alone under link');
}

done_testing;
