#!/usr/bin/perl
use strict;
use warnings;
use Test::More;
use FindBin;
use Cwd ();
use Config ();
use File::Temp qw(tempdir);
use File::Path qw(mkpath);

use lib "$FindBin::Bin/../lib";
use lib "$FindBin::Bin/lib";
use ShellQuote qw(shq);

my $LIB = "$FindBin::Bin/../lib";
my $CLI = "$FindBin::Bin/../bin/slimpack";

sub file_content {
    my ($path) = @_;
    open my $fh, '<', $path or die "Cannot read $path: $!";
    local $/;
    my $c = <$fh>;
    close $fh;
    return $c;
}

my ($td, $td2);
sub run_cli {
    my @args = @_;
    # bundle.t exercises the bundler directly; use the explicit 'bundle' step
    # unless 'pack' (the full fatpack pipeline) is asked for.
    my $sub = (@args && $args[0] =~ /^(?:bundle|pack)$/) ? shift @args : 'bundle';
    unshift @args, ('--lib', "$td/lib")    unless grep { $_ eq '--lib' } @args;
    unshift @args, ('--fatlib', "$td/fatlib") unless grep { $_ eq '--fatlib' } @args;
    unshift @args, '--no-rename-modules'
        unless grep { /^--(?:no-)?rename-modules$/ } @args;
    unshift @args, $sub;
    my @cover;
    if ($ENV{COVER_DB}) {
        my $sel = join ',', '-silent,+select,App/SlimPacker', '+select,bin/slimpack';
        @cover = ("-MDevel::Cover=-db,$ENV{COVER_DB},$sel");
    }
    my $cmd = join ' ', map { shq($_) } $^X, "-I$LIB", @cover, $CLI, @args;
    my $out = `$cmd 2>&1`;
    $out =~ s/^Devel::Cover:.*\n//mg;
    my $rc  = $? >> 8;
    return ($out, $rc);
}

sub write_fixture {
    my ($path, $content) = @_;
    open my $fh, '>', $path or die "Cannot write $path: $!";
    print {$fh} $content;
    close $fh;
}

{
    $td  = tempdir(CLEANUP => 1);
    $td2 = tempdir(CLEANUP => 1);
    mkpath("$td/lib/App/Lab/Adapter/Sub");
    mkpath("$td/bin");
    mkpath("$td/fatlib");

    write_fixture("$td/lib/App/MyMod.pm", <<'MOD');
package App::MyMod;
use strict; use warnings;
# keep me
sub greet {
    my $who = shift;
    return "hi " . $who;
}
1;
MOD
    write_fixture("$td/bin/myapp", <<'BOOT');
#!/usr/bin/perl
use lib 'lib';
use App::MyMod;
# boot comment
print App::MyMod::greet('cli'), "\n";
BOOT

    mkpath("$td/lib/App/Lab/Adapter");
    write_fixture("$td/lib/App/Lab/Adapter/A.pm", "package App::Lab::Adapter::A;\n1;\n");
    write_fixture("$td/lib/App/Lab/Adapter/B.pm", "package App::Lab::Adapter::B;\n1;\n");
    write_fixture("$td/lib/App/Lab/Adapter/Sub/C.pm", "package App::Lab::Adapter::Sub::C;\n1;\n");
    write_fixture("$td/bin/lab", <<'LAB');
use Module::Pluggable (
    search_path => 'App::Lab::Adapter',
);
use strict; use warnings;
print join(',', sort plugins()), "\n";
LAB

write_fixture("$td/fatlib/Std.pm", <<'FAT');
package Std;
# fatlib comment kept by convention
use strict;
my $fat_long_name = 1;
sub fat { return $fat_long_name + 1 }
1;
FAT
    # pack_string stress fixtures: one module whose minified source contains a
    # quote and a q{...}-with-backslash, both still load and run byte-identically
    # through deflate+base64 round-trip.  
    write_fixture("$td/lib/App/QuOt.pm", "package App::QuOt;\nsub once { return \"he said 'hi'\" }\n1;\n");
    write_fixture("$td/lib/App/Back.pm", "package App::Back;\nsub twice { return \"a\\\\b\" }\n1;\n");
    write_fixture("$td/bin/quback", <<'QBOOT');
#!/usr/bin/perl
use lib 'lib';
use App::QuOt;
use App::Back;
print App::QuOt::once(), "\n";
print App::Back::twice(), "\n";
QBOOT
    my ($out, $rc, $c);

    # -- plain bundle (compression is ON by default)
    ($out, $rc) = run_cli('-o', "$td/myapp_bundled", '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, 'build script exits 0';
    ok -f "$td/myapp_bundled", 'output file created';
    SKIP: {
        skip 'the executable bit means nothing on Windows', 1 if $^O eq 'MSWin32';
        ok -x "$td/myapp_bundled", 'output file is executable';
    }
    $c = file_content("$td/myapp_bundled");
    like $c, qr/^#!\/usr\/bin\/perl\n/, 'shebang first line';
    like $c, qr/SlimPacked::/, 'lazy @INC hook emitted';
    like $c, qr/"App\/MyMod\.pm"=>/, 'bundled module source held in hook map';
    unlike $c, qr/\$INC\{'App\/MyMod\.pm'\}=1;/, 'no eager %INC prefill';
    unlike $c, qr/# keep me/, 'module comments minified (default)';
    unlike $c, qr/# boot comment/, 'program comments minified (default)';
    unlike $c, qr/\$who/, 'short variable renamed (strings with it would block, fixture avoids that)';
    unlike $c, qr/use lib/, 'use lib stripped from program';
    like $c, qr/BEGIN\{my%c=\(/, 'compact loader: single BEGIN{my%c=(...) block';
    like $c, qr/bless\\%c,\$d;/, 'compact loader: bless+unshift {$d} fragment';
    unlike $c, qr/__SLPACK_ENTRIES__/, 'loader placeholder spliced away';
    like $c, qr/use Compress::Raw::Zlib \(\);/, 'compressed loader: core zlib loaded';
    unlike $c, qr/use MIME::Base64/, 'default loader is binary: no base64 dependency';
    unlike $c, qr/[\x0d\x1a]/, 'default bundle contains no CR or ctrl-Z bytes';
    my ($table) = $c =~ /BEGIN\{my%c=\((.*?)\);my%u=/s
        or die "cannot locate module table in bundle";
    unlike $table, qr/\\\$/, 'module table has no escaped sigils (all single-quoted)';
    like $table, qr/"App\/MyMod\.pm"=>'/, 'module source a quoted literal in table (binary, default)';
    unlike $table, qr/package App::MyMod;/, 'compressed source not embedded verbatim';
    like $table, qr/"__MAIN__"=>'/, 'boot program entry in table (binary, default)';
    unlike $c, qr/print App::MyMod::greet\('cli'\),/, 'boot program text not embedded verbatim (compressed)';
    is `"$^X" "$td/myapp_bundled"`, "hi cli\n", 'bundled script runs standalone';
    {
        local $ENV{PERL5LIB};
        is `"$^X" "$td/myapp_bundled"`, "hi cli\n", 'compressed bundle runs with @INC pruned';
    }

    # -- no-compress: identical behavior from visible, readable source literals
    ($out, $rc) = run_cli('-o', "$td/myapp_plain", '--no-compress', '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, '--no-compress build exits 0';
    $c = file_content("$td/myapp_plain");
    unlike $c, qr/use Compress::Raw::Zlib/, '--no-compress omits zlib loader';
    my ($table3) = $c =~ /BEGIN\{my%c=\((.*?)\);my\$d=/s
        or die "cannot locate module table in plain bundle";
    like $table3, qr/"App\/MyMod\.pm"=>'package App::MyMod;/, 'plain: module code embedded as single-quoted literal (pack_string)';
    is `"$^X" "$td/myapp_plain"`, "hi cli\n", 'plain bundle runs standalone';
    is `"$^X" "$td/myapp_plain"`, `"$^X" "$td/myapp_bundled"`, 'compressed and plain bundles behave identically';

    # -- no-binary: base64 entries, a plain text file at the cost of size
    ($out, $rc) = run_cli('-o', "$td/myapp_base64", '--no-binary', '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, '--no-binary build exits 0';
    $c = file_content("$td/myapp_base64");
    like $c, qr/use Compress::Raw::Zlib \(\);/, 'base64 loader: core zlib loaded';
    like $c, qr/use MIME::Base64 qw\(decode_base64\);/, 'base64 loader: core base64 loaded';
    my ($btable) = $c =~ /BEGIN\{my%c=\((.*?)\);my\$x=/s
        or die "cannot locate module table in base64 bundle";
    like $btable, qr/"App\/MyMod\.pm"=>'[A-Za-z0-9+\/=]+'/, 'module source deflate+base64 in table';
    unlike $btable, qr/package App::MyMod;/, 'base64 source not embedded verbatim';
    unlike $c, qr/[^\t\n\x20-\x7e]/, '--no-binary bundle is pure printable ASCII';
    cmp_ok length(file_content("$td/myapp_bundled")), '<', length($c),
        'default binary bundle smaller than --no-binary bundle';
    is `"$^X" "$td/myapp_base64"`, "hi cli\n", '--no-binary bundle runs standalone';

    # -- --binary without compression is refused
    ($out, $rc) = run_cli('-o', "$td/myapp_nope", '--binary', '--no-compress', '--lib', "$td/lib", "$td/bin/myapp");
    isnt $rc, 0, '--binary --no-compress is an error';
    like $out, qr/--binary needs compression/, '--binary --no-compress error message';

    # -- explicit --compress flag (default, but the switch must work)
    ($out, $rc) = run_cli('-o', "$td/myapp_comp", '--compress', '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, '--compress flag build exits 0';
    like file_content("$td/myapp_comp"), qr/use Compress::Raw::Zlib \(\);/, '--compress embeds compressed loader';
    is `"$^X" "$td/myapp_comp"`, "hi cli\n", '--compress bundle runs';

    # -- a boot program with __DATA__/__END__ is compressed like everything
    #    else: the data section is split into its own '__DATA__' entry and
    #    the loader aliases *main::DATA to an in-memory handle over it
    write_fixture("$td/bin/dataapp", <<'DL');
#!/usr/bin/perl
use lib 'lib';
use App::MyMod;
print App::MyMod::greet('d'), "\n" . <DATA>;
print "rest: $_" while <DATA>;
__DATA__
data line
more data
DL
    ($out, $rc) = run_cli('-o', "$td/dataapp_bundled", '--lib', "$td/lib", "$td/bin/dataapp");
    is $rc, 0, 'data-section boot build exits 0';
    unlike $out, qr/uncompressed/, 'no warning: data-section boot program is compressed now';
    my $dc = file_content("$td/dataapp_bundled");
    unlike $dc, qr/^__DATA__$/m, 'no verbatim __DATA__ section in the bundle';
    unlike $dc, qr/data line/, 'data section not embedded verbatim';
    like $dc, qr/fileno\*main::DATA/, 'loader guards an already-open main::DATA';
    like $dc, qr/\*main::DATA=/, 'loader aliases *main::DATA';
    my ($dt) = $dc =~ /BEGIN\{my%c=\((.*?)\);my%u=/s
        or die "cannot locate module table in data bundle";
    like $dt, qr/"__MAIN__"=>'/, 'boot program compressed despite data section';
    like $dt, qr/"__DATA__"=>'/, 'data section compressed as its own entry';
    is `"$^X" "$td/dataapp_bundled"`, "hi d\ndata line\nrest: more data\n", 'data-section bundle runs (module + <DATA>)';
    is `"$^X" "$td/dataapp_bundled"`, `"$^X" -I"$td/lib" "$td/bin/dataapp"`, 'data-section bundle matches running the raw script';

    # -- same boot program under --no-binary
    ($out, $rc) = run_cli('-o', "$td/dataapp_base64", '--no-binary', '--lib', "$td/lib", "$td/bin/dataapp");
    is $rc, 0, 'data-section --no-binary build exits 0';
    like file_content("$td/dataapp_base64"), qr/"__DATA__"=>'[A-Za-z0-9+\/=]+'/,
        'data section deflate+base64 under --no-binary';
    is `"$^X" "$td/dataapp_base64"`, "hi d\ndata line\nrest: more data\n", 'data-section --no-binary bundle runs';

    # -- a boot program that bundles no modules at all still builds a valid
    #    table (the __MAIN__/__DATA__ entries must not leave a stray comma)
    write_fixture("$td/bin/lonely", "print 'solo: ' . <DATA>;\n__DATA__\nok\n");
    mkpath("$td/emptylib"); mkpath("$td/emptyfat");
    ($out, $rc) = run_cli('-o', "$td/lonely_bundled", '--lib', "$td/emptylib", '--fatlib', "$td/emptyfat", "$td/bin/lonely");
    is $rc, 0, 'module-less boot build exits 0';
    is `"$^X" "$td/lonely_bundled"`, "solo: ok\n", 'module-less bundle runs (boot + data only)';

    # -- shebang: the boot script's own is kept (tested on myapp above); a
    #    script without one gets the portable env form, --shebang overrides
    like file_content("$td/lonely_bundled"), qr{^#!/usr/bin/env perl\n},
        'shebang-less boot script gets #!/usr/bin/env perl';
    ($out, $rc) = run_cli('-o', "$td/lonely_sb", '--shebang', '/opt/perl/bin/perl -w',
        '--lib', "$td/emptylib", '--fatlib', "$td/emptyfat", "$td/bin/lonely");
    is $rc, 0, '--shebang build exits 0';
    like file_content("$td/lonely_sb"), qr{^#!/opt/perl/bin/perl -w\n},
        '--shebang overrides the bundle shebang (#! added)';

    # -- the Sub::Defer pattern: a q[...] template string-eval'd at runtime,
    #    closing over a file lexical, a sub and the package name.  None of the
    #    rename passes may touch names referenced from such a string.
    write_fixture("$td/lib/App/Evalish.pm", <<'EV');
package App::Evalish;
use strict; use warnings;
my $undeferred;
my $template = q[ package App::Evalish; $undeferred ||= boost(); $undeferred ];
sub boost { 41 }
# run() must mention $undeferred, or perls <= 5.18 don't close over it and
# the eval warns "Variable $undeferred is not available"
sub run { my $v = eval $template; die $@ if $@; die 'stale' unless $v == $undeferred; $v + 1 }
1;
EV
    write_fixture("$td/bin/evapp", "use lib 'lib';\nuse App::Evalish;\nprint App::Evalish::run(), \"\\n\";\n");
    ($out, $rc) = run_cli('--rename-modules', '-o', "$td/evapp_bundled", '--lib', "$td/lib", "$td/bin/evapp");
    is $rc, 0, 'string-eval template build exits 0';
    is `"$^X" "$td/evapp_bundled"`, "42\n", 'q[...] template bundle runs (lexical, sub and package all frozen)';

    # -- pack_string endings under a real bundle: quote-rich module must land
    #    in a q<delim> literal, backslash module in an escaped single-quote,
    #    and both must still run against the embedded copies.
    ($out, $rc) = run_cli('-o', "$td/quback_plain", '--no-compress', '--lib', "$td/lib", "$td/bin/quback");
    is $rc, 0, 'quback --no-compress build exits 0';
    $c = file_content("$td/quback_plain");
    like $c, qr/"App\/QuOt\.pm"=>q\^/, 'quote-rich module embedded via q<delim> literal';
    like $c, qr/"App\/Back\.pm"=>'/, 'backslash module embedded as escaped single-quote (no perlstring)';
    my ($table2) = $c =~ /BEGIN\{my%c=\((.*?)\);my\$d=/s
        or die "cannot locate module table in quback bundle";
    unlike $table2, qr/\\\$/ , 'quback table has no perlstring sigil escapes';
    is `"$^X" "$td/quback_plain"`, "he said 'hi'\na\\b\n", 'q-delim and fallback modules run standalone';
    {
        local $ENV{PERL5LIB};
        is `"$^X" "$td/quback_plain"`, "he said 'hi'\na\\b\n", 'plain stress bundle runs with @INC pruned';
    }

    # -- compressed equivalents of the same fixtures, incl. binary-clean
    #    round-trip of the backslash module through deflate/inflate
    ($out, $rc) = run_cli('-o', "$td/quback_bundled", '--lib', "$td/lib", "$td/bin/quback");
    is $rc, 0, 'quback build exits 0';
    $c = file_content("$td/quback_bundled");
    my ($tableq) = $c =~ /BEGIN\{my%c=\((.*?)\);my%u=/s
        or die "cannot locate module table in quback bundle";
    like $tableq, qr/"App\/QuOt\.pm"=>'/, 'quote-rich module compressed into table';
    is `"$^X" "$td/quback_bundled"`, "he said 'hi'\na\\b\n", 'compressed backslash/quotes round-trip byte-identically';
    is `"$^X" "$td/quback_bundled"`, `"$^X" "$td/quback_plain"`, 'compressed and plain quback behave identically';

    # -- unpacklisted (no .packlist) module pulled from @INC via $INC fallback
    #    A module installed into a dir on @INC with no .packlist (Debian /
    #    hand-installed) must still be bundled by the `bundle` subcommand.
    my $xp = "$td/extrainc";
    mkpath("$xp/App/Extra");
    write_fixture("$xp/App/Extra/NoPacklist.pm", "package App::Extra::NoPacklist;\nsub msg { 'extra' }\n1;\n");
    write_fixture("$td/bin/eed", "use App::Extra::NoPacklist;\nprint App::Extra::NoPacklist->msg, \"\\n\";\n");
    {
        my $old_p5l = $ENV{PERL5LIB};
        local $ENV{PERL5LIB} = join($Config::Config{path_sep}, $xp, ($old_p5l // ()));
        ($out, $rc) = run_cli('--lib', "$td/lib", '--fatlib', "$td/fatlib", '-o', "$td/eed_bundled", "$td/bin/eed");
        is $rc, 0, 'unpacklisted-module build exits 0';
        $c = file_content("$td/eed_bundled");
        like $c, qr/"App\/Extra\/NoPacklist\.pm"=>/, 'no-packlist module bundled from @INC';
        is `"$^X" "$td/eed_bundled"`, "extra\n", 'unpacklisted-module bundle runs standalone';
        {
            local $ENV{PERL5LIB};
            is `"$^X" "$td/eed_bundled"`, "extra\n", 'unpacklisted-module bundle runs with @INC pruned';
        }
    }

    # -- core modules are never bundled, even when a bundled dep uses them
    #    A lib module that `use Carp` (core) must not drag Carp into the bundle.
    my $coredir = "$td/lib/App/CoreDep";
    mkpath($coredir);
    write_fixture("$td/lib/App/CoreDep.pm", "package App::CoreDep;\nuse Carp;\nsub boom { croak 'x' }\n1;\n");
    write_fixture("$td/bin/coredep", "use App::CoreDep;\nprint \"ok\\n\";\n");
    ($out, $rc) = run_cli('--lib', "$td/lib", '--fatlib', "$td/fatlib", '-o', "$td/cd_bundled", "$td/bin/coredep");
    is $rc, 0, 'core-dep build exits 0';
    $c = file_content("$td/cd_bundled");
    like $c, qr/"App\/CoreDep\.pm"=>/, 'non-core dep module bundled';
    unlike $c, qr/"Carp\.pm"=>/, 'core module (Carp) NOT bundled';
    unlike $c, qr/"Config\.pm"=>/, 'core module (Config) NOT bundled';
    is `"$^X" "$td/cd_bundled"`, "ok\n", 'core-dep bundle runs standalone';

    # -- deeply-nested unpacklisted module: exercises _mod_to_path and is_core
    #    A two-level deep non-core module chain with no .packlist, requiring
    #    _mod_to_path to correctly normalise Foo::Bar::Baz → Foo/Bar/Baz.pm,
    #    and Module::CoreList::is_core to be loadable in the standalone bundle path.
    my $deep = "$td/deepinc/Deep/Pkg/Sub";
    mkpath($deep);
    write_fixture("$td/deepinc/Deep/Pkg.pm", "package Deep::Pkg;\nsub greeting { 'deep' }\n1;\n");
    write_fixture("$td/deepinc/Deep/Pkg/Sub.pm", "package Deep::Pkg::Sub;\nsub nested { 'nested' }\n1;\n");
    write_fixture("$td/bin/deepboot", "use Deep::Pkg;\nuse Deep::Pkg::Sub;\nprint Deep::Pkg::greeting() . q{ } . Deep::Pkg::Sub::nested() . qq{\\n};\n");
    my $old_p5l3 = $ENV{PERL5LIB};
    local $ENV{PERL5LIB} = join($Config::Config{path_sep}, "$td/deepinc", ($old_p5l3 // ()));
    ($out, $rc) = run_cli('--lib', "$td/lib", '--fatlib', "$td/fatlib", '-o', "$td/deep_bundled", "$td/bin/deepboot");
    is $rc, 0, 'deep-nested build exits 0';
    diag $out if $rc;
    $c = file_content("$td/deep_bundled");
    like $c, qr/"Deep\/Pkg\.pm"=>/, 'deep module bundled (path normalised)';
    like $c, qr/"Deep\/Pkg\/Sub\.pm"=>/, 'deep submodule bundled (path normalised)';
    {
        local $ENV{PERL5LIB};
        is `"$^X" "$td/deep_bundled"`, "deep nested\n", 'deep-nested bundle runs standalone';
    }

    # -- output to stdout
    ($out, $rc) = run_cli('-o', '-', '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, 'stdout build exits 0';
    like $out, qr/^#!\/usr\/bin\/perl\n/, 'stdout build has shebang';

    # -- default output a.out in cwd
    my $prev = Cwd::getcwd;
    chdir $td or die "chdir $td: $!";
    ($out, $rc) = run_cli('--lib', "$td/lib", "$td/bin/myapp");
    chdir $prev or die "chdir $prev: $!";
    is $rc, 0, 'default-output build exits 0';
    ok -f "$td/a.out", 'defaults to ./a.out';
    unlink "$td/a.out";

    # -- no-minify
    ($out, $rc) = run_cli('-o', "$td/nm", '--no-minify', '--no-compress', '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, '--no-minify build exits 0';
    $c = file_content("$td/nm");
    like $c, qr/# keep me/, '--no-minify keeps module comments';
    like $c, qr/# boot comment/, '--no-minify keeps program comments';
    like $c, qr/\$who/, '--no-minify keeps variable names';

    # -- no-rename: minify (drop comments) but leave variable names untouched
    ($out, $rc) = run_cli('-o', "$td/nr", '--no-rename', '--no-compress', '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, '--no-rename build exits 0';
    $c = file_content("$td/nr");
    unlike $c, qr/# keep me/, '--no-rename minifies module comments';
    like $c, qr/\$who/, '--no-rename keeps variable names';
    is `"$^X" "$td/nr"`, "hi cli\n", '--no-rename bundle runs standalone';

    # -- plugin inlining (default on)
    ($out, $rc) = run_cli('-o', "$td/lab_bundled", '--no-compress', '--lib', "$td/lib", "$td/bin/lab");
    is $rc, 0, 'inline-plugins build exits 0';
$c = file_content("$td/lab_bundled");
like $c, qr/"App::Lab::Adapter::A","App::Lab::Adapter::B"/, 'plugin classes inlined, sorted, one level';
my ($pluglist) = $c =~ /\bsort\s*\(\s*((?:"[^"]+")(?:\s*,\s*"[^"]+")*)\)/;
is $pluglist, '"App::Lab::Adapter::A","App::Lab::Adapter::B"', 'exactly the one-level plugins inlined';
unlike $c, qr/\Quse Module::Pluggable\E/, 'Module::Pluggable removed from bundle';
is `"$^X" "$td/lab_bundled"`, "App::Lab::Adapter::A,App::Lab::Adapter::B\n", 'inlined script runs without Module::Pluggable';

    # -- no-inline-plugins
    ($out, $rc) = run_cli('-o', "$td/nip", '--no-inline-plugins', '--no-compress', '--lib', "$td/lib", "$td/bin/lab");
    is $rc, 0, '--no-inline-plugins build exits 0';
    $c = file_content("$td/nip");
    like $c, qr/Module::Pluggable/, '--no-inline-plugins keeps Module::Pluggable';
    like $c, qr/plugins\(\)/, '--no-inline-plugins keeps plugins() call';

    # -- fatlib bundled verbatim; lib minified
    ($out, $rc) = run_cli('-o', "$td/mix", '--no-compress', '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, 'build with fatlib exits 0';
    $c = file_content("$td/mix");
    like $c, qr/package Std;/, 'fatlib module bundled';
    unlike $c, qr/# fatlib comment/, 'fatlib comment stripped (still minified)';
    like $c, qr/\$fat_long_name/, 'fatlib variables NOT renamed';
    unlike $c, qr/package App::MyMod;.*?\$who/s, 'lib module minified (var renamed)';

    # -- -e overrides positional script
    ($out, $rc) = run_cli('-o', "$td/ovr", '-e', 'print qq(override )', "$td/bin/myapp");
    is $rc, 0, '-e override build exits 0';
    like $out, qr/ignoring script/, '-e warns about ignored script';
    is `"$^X" "$td/ovr"`, 'override ', '-e snippet wins over script';

    # -- -M module prepended to script
    ($out, $rc) = run_cli('-o', "$td/strict", '-M', 'strict', '--no-compress', '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 0, '-M build exits 0';
    is `"$^X" "$td/strict"`, "hi cli\n", '-M script runs';
    like file_content("$td/strict"), qr/use strict;\s*use App::MyMod;\s*print App::MyMod::\w+\('cli'\),"\\n";/, '-M line prepended before boot script (minified)';

    # -- -M list + -e program
    ($out, $rc) = run_cli('-o', "$td/ul", '--no-compress', '-M', 'List::Util=sum', '-e', 'print sum(1..100)');
    is $rc, 0, '-M/-e program builds';
my $ulc = file_content("$td/ul");
like $ulc, qr/use List::Util qw\(sum\);\s*print sum\(1\.\.100\)/, '-M/-e both honored';
is `"$^X" "$td/ul"`, '5050', '-M List::Util=sum -e program runs';

    # -- -E enables features
    ($out, $rc) = run_cli('-o', "$td/sayb", '--no-compress', '-E', 'say "bye";');
    is $rc, 0, '-E program builds';
    like file_content("$td/sayb"), qr/feature->import\(':all'\).*?say "bye";/s, '-E prepends feature pragma';
    is `"$^X" "$td/sayb"`, "bye\n", '-E program runs';

    # -- multiple -m
    ($out, $rc) = run_cli('-o', "$td/multi_m", '--no-compress', '-m', 'Carp', '-m', 'strict', '-e', 'print qq(ok)');
    is $rc, 0, 'multiple -m builds';
    my $mc = file_content("$td/multi_m");
    like $mc, qr/use Carp\(\);\s*use strict\(\);\s*print qq\(ok\)/, 'first -m as use X (); followed by second -m';
    is `"$^X" "$td/multi_m"`, 'ok', 'multiple -m program runs';

    # -- bad option → Getopt fails, exit 2
    ($out, $rc) = run_cli('--bogus-flag', '-o', "$td/x", '--lib', "$td/lib", "$td/bin/myapp");
    is $rc, 2, 'unknown option exits 2';
    like $out, qr/Unknown option/, 'unknown option reported';

    # -- missing program
    ($out, $rc) = run_cli();
    isnt $rc, 0, 'no script exits nonzero';
    like $out, qr/missing boot script/, 'dies with usage';

    # -- nonexistent script file
    ($out, $rc) = run_cli('-o', "$td/x", '--lib', "$td/lib", "$td/nope.pl");
    isnt $rc, 0, 'missing script file exits nonzero';
    like $out, qr/Cannot read boot script/, 'reports unreadable boot script';

    # -- unwritable output path
    ($out, $rc) = run_cli('-o', "$td/nodir/out", '--lib', "$td/lib", "$td/bin/myapp");
    isnt $rc, 0, 'unwritable output exits nonzero';
    like $out, qr/Cannot write/, 'reports unwritable output';

    # -- unreadable module file under lib (reachable dependency)
    SKIP: {
        mkpath("$td2/lib/App");
        write_fixture("$td2/lib/App/MyMod.pm", "package App::MyMod;\nuse App::Locked;\n1;\n");
        my $unread = "$td2/lib/App/Locked.pm";
        write_fixture($unread, "package App::Locked;\n1;\n");
        chmod 0000, $unread;
        # root (and Cygwin administrators) read chmod-0 files anyway; probe
        if (open my $fh, '<', $unread) {
            close $fh;
            chmod 0644, $unread;
            skip 'chmod 0000 is not enforced for this user', 2;
        }
        ($out, $rc) = run_cli('-o', "$td2/x", '--lib', "$td2/lib", '--fatlib', "$td/fatlib", "$td/bin/myapp");
        chmod 0644, $unread;
        isnt $rc, 0, 'unreadable reachable module exits nonzero';
        like $out, qr/Cannot read/, 'reports unreadable reachable module';
    }

    # -- default: only reachable lib modules bundled, unused omitted
    {
        my $td3 = tempdir(CLEANUP => 1);
        mkpath("$td3/lib/App/Reachable");
        write_fixture("$td3/lib/App/Reachable.pm",     "package App::Reachable; sub x { 1 }\n1;\n");
        write_fixture("$td3/lib/App/Reachable/Sub.pm", "use App::Reachable;\npackage App::Reachable::Sub;\n1;\n");
        write_fixture("$td3/lib/App/Unused.pm",        "package App::Unused; sub y { 99 }\n1;\n");
        mkpath("$td3/bin");
        write_fixture("$td3/bin/prog", "use App::Reachable::Sub; print App::Reachable::x(), \"\n\";");
        ($out, $rc) = run_cli('-o', "$td3/out", '--no-compress', '--lib', "$td3/lib", '--fatlib', "$td/fatlib", "$td3/bin/prog");
        is $rc, 0, 'reachable-only build exits 0';
        $c = file_content("$td3/out");
        like $c, qr/package App::Reachable::Sub;/, 'directly-used module bundled';
        like $c, qr/package App::Reachable;/,      'transitive dependency bundled';
        unlike $c, qr/package App::Unused;/,       'unused module NOT bundled';
        is `"$^X" "$td3/out"`, "1\n", 'reachable-only bundle runs';
    }

    # -- --bundle-lib-all: every lib module bundled
    {
        my $td4 = tempdir(CLEANUP => 1);
        mkpath("$td4/lib/App");
        write_fixture("$td4/lib/App/Used.pm",   "package App::Used; 1;\n");
        write_fixture("$td4/lib/App/Unused.pm", "package App::Unused; 1;\n");
        mkpath("$td4/bin");
        write_fixture("$td4/bin/prog", "use App::Used;");
        ($out, $rc) = run_cli('-o', "$td4/out", '--no-compress', '--bundle-lib-all', '--lib', "$td4/lib", '--fatlib', "$td4/fatlib", "$td4/bin/prog");
        is $rc, 0, '--bundle-lib-all build exits 0';
        $c = file_content("$td4/out");
        like $c, qr/package App::Used;/,   'used module bundled';
        like $c, qr/package App::Unused;/, 'unused module bundled with --bundle-lib-all';
    }

    # -- plugin search_path force-includes classes even if not use'd
    {
        my $td5 = tempdir(CLEANUP => 1);
        mkpath("$td5/lib/App/Plug");
        write_fixture("$td5/lib/App/Plug/Alpha.pm", "package App::Plug::Alpha; 1;\n");
        write_fixture("$td5/lib/App/Plug/Beta.pm",  "package App::Plug::Beta; 1;\n");
        mkpath("$td5/lib/App/Plug/Deep");
        write_fixture("$td5/lib/App/Plug/Deep/Gamma.pm", "package App::Plug::Deep::Gamma; 1;\n");
        mkpath("$td5/bin");
        write_fixture("$td5/bin/prog", 'use Module::Pluggable (search_path => "App::Plug"); my @p = plugins();');
        ($out, $rc) = run_cli('-o', "$td5/out", '--no-compress', '--lib', "$td5/lib", '--fatlib', "$td5/fatlib", "$td5/bin/prog");
        is $rc, 0, 'plugin search_path build exits 0';
        $c = file_content("$td5/out");
        like $c, qr/package App::Plug::Alpha;/,  'plugin Alpha force-included';
        like $c, qr/package App::Plug::Beta;/,   'plugin Beta force-included';
        unlike $c, qr/package App::Plug::Deep/,  'nested Gamma NOT force-included (one-level only)';
    }

    # -- unresolved dependency warning
    {
        my $td6 = tempdir(CLEANUP => 1);
        mkpath("$td6/lib");
        mkpath("$td6/bin");
        write_fixture("$td6/bin/prog", 'use NonExistent::Module; print "hi\n"');
        ($out, $rc) = run_cli('-o', "$td6/out", '--lib', "$td6/lib", '--fatlib', "$td6/fatlib", "$td6/bin/prog");
        like $out, qr/unresolved dependencies/, 'warns about unresolved deps';
        like $out, qr/NonExistent::Module/,      'names the unresolved module';
    }

    # -- module renaming (--rename-modules, the default) and --rename-exports
    {
        my $tdm = tempdir(CLEANUP => 1);
        mkpath("$tdm/lib/App/Pack");
        mkpath("$tdm/bin");
        mkpath("$tdm/fatlib");
        write_fixture("$tdm/lib/App/Pack/Thing.pm", <<'THING');
package App::Pack::Thing;
use strict; use warnings;
sub new { my $class = shift; bless {}, $class }
sub greet { my ($self, $who) = @_; return "hi " . $who }
sub me { return "App::Pack::Thing" }
1;
THING
        # A mini exporter written without Exporter (which would only bloat the
        # bundle): can('name') + typeglob install is exactly the seam
        # --rename-exports watches.
        write_fixture("$tdm/lib/App/Pack/Chair.pm", <<'CHAIR');
package App::Pack::Chair;
use strict; use warnings;
our @EXPORT_OK = qw(squeak);
sub import {
    my $class = shift;
    no strict 'refs';
    for my $name (@_) {
        my $code = $class->can($name);
        *{caller() . '::' . $name} = $code if $code;
    }
}
sub new { my $class = shift; bless {}, $class }
sub squeak { return 42 }
sub via_can { my $o = shift; return $o->can('squeak') ? $o->squeak : 'none' }
1;
CHAIR
        write_fixture("$tdm/bin/packer", <<'PBOOT');
#!/usr/bin/perl
use lib 'lib';
require "App/Pack/Thing.pm";
use App::Pack::Thing;
use App::Pack::Chair qw(squeak);
my $t = App::Pack::Thing->new;
my $c = App::Pack::Chair->new;
print $t->greet('c'), "\n";
print squeak(), " ", $c->via_can, "\n";
PBOOT

        # Default rename-modules on: loader keys and sources agree with the
        # renamed `package`/`use`, INCLUDING each package's leaf component,
        # and a string-form `require` still resolves.
        ($out, $rc) = run_cli('--rename-modules', '--no-rename-subs',
            '--no-rename-vars', '-o', "$tdm/pkrm", '--no-compress',
            '--lib', "$tdm/lib", '--fatlib', "$tdm/fatlib", "$tdm/bin/packer");
        is $rc, 0, 'rename-modules build exits 0';
        $c = file_content("$tdm/pkrm");
        unlike $c, qr/"App\/Pack\/Thing\.pm"=>/, 'loader key no longer the original path';
        like $c, qr/"\w+(?:\/\w+)+\.pm"=>/,      'loader key rewritten to short components (leaf renamed too)';
        like $c, qr/package \w+(?:::\w+)+;/,      'package declaration renamed, leaf renamed too';
        like $c, qr/use \w+(?:::\w+)+ qw/,        'use statement renamed in step';
        like $c, qr/require "\w+(?:\/\w+)+\.pm";/, 'string-form require path rewritten';
        unlike $c, qr/App::Pack::(?:Thing|Chair)/, 'no original package name left';
        is `"$^X" "$tdm/pkrm"`, "hi c\n42 42\n", 'rename-modules bundle runs standalone';

        # A single-component package (no ::) keeps its name.
        write_fixture("$tdm/lib/Std.pm", <<'STD');
package Std;
use strict; use warnings;
#  $td/bin/stds is a single-component main that only calls Std::ans().
my $fat_long_name = 1;
sub ans { return $fat_long_name + 41 }
1;
STD
        write_fixture("$tdm/bin/stds", <<'SBOOT');
#!/usr/bin/perl
use lib 'lib';
require "Std.pm";
use Std;
print "build " . Std::ans() . "\n";
SBOOT
        ($out, $rc) = run_cli('--rename-modules', '-o', "$tdm/pkstd",
            '--no-compress', '--lib', "$tdm/lib", '--fatlib', "$tdm/fatlib", "$tdm/bin/stds");
        is $rc, 0, 'standalone-main build exits 0';
        $c = file_content("$tdm/pkstd");
        like $c, qr/"Std\.pm"=>/,        'single-component loader key kept';
        like $c, qr/package Std;/,        'single-component package kept';
        like $c, qr/require "Std\.pm";/,  'Std.pm string require kept';
        is `"$^X" "$tdm/pkstd"`, "build 42\n",   'standalone-main bundle runs';

        # --no-rename-modules keeps the original names (default alone does not
        # break existing bundles).
        ($out, $rc) = run_cli('--no-rename-modules', '-o', "$tdm/pknrm",
            '--no-compress', '--lib', "$tdm/lib", '--fatlib', "$tdm/fatlib", "$tdm/bin/packer");
        is $rc, 0, 'no-rename-modules build exits 0';
        $c = file_content("$tdm/pknrm");
        like $c, qr/"App\/Pack\/Thing\.pm"=>/,   'loader key kept verbatim';
        like $c, qr/package App::Pack::Thing;/,   'package declaration kept';
        is `"$^X" "$tdm/pknrm"`, "hi c\n42 42\n", 'no-rename-modules bundle runs';

        # --rename-exports: sub names that only pass through the export/import
        # protocol (no display strings) are shortened in step across modules.
        ($out, $rc) = run_cli('--rename-modules', '--rename-exports',
            '--no-rename-vars', '-o', "$tdm/pkex", '--no-compress',
            '--lib', "$tdm/lib", '--fatlib', "$tdm/fatlib", "$tdm/bin/packer");
        is $rc, 0, 'rename-exports build exits 0';
        $c = file_content("$tdm/pkex");
        like $c, qr/\@EXPORT_OK=qw\(\w+\)/,   'export list entry renamed';
        unlike $c, qr/qw\(squeak\)/,         'squeak no longer verbatim in qw lists';
        unlike $c, qr/sub squeak\{/,         'squeak sub renamed';
        is `"$^X" "$tdm/pkex"`, "hi c\n42 42\n", 'rename-exports bundle runs standalone';

        # --rename-exports OFF freezes names that would round-trip through a
        # can()/import() string (the historical behavior).
        ($out, $rc) = run_cli('--rename-modules', '--no-rename-exports',
            '--no-rename-vars', '-o', "$tdm/pknoex", '--no-compress',
            '--lib', "$tdm/lib", '--fatlib', "$tdm/fatlib", "$tdm/bin/packer");
        is $rc, 0, 'no-rename-exports build exits 0';
        $c = file_content("$tdm/pknoex");
        like $c, qr/qw\(squeak\)/,      'squeak frozen in qw lists without rename-exports';
        like $c, qr/sub squeak\{/,      'squeak sub kept when rename-exports off';
        is `"$^X" "$tdm/pknoex"`, "hi c\n42 42\n", 'no-rename-exports bundle runs standalone';
    }
}

# second tempdir for error-path tests that mess with permissions

# ── real-world bundle: a small Moo program, with and without module renaming.
#    Moo installs subs through globs, builds code from strings (Sub::Quote)
#    and looks classes up by name, so it exercises every rename pass.  The
#    fatlib is copied from the installed Moo, so the test follows whatever
#    Moo version is around and is skipped without it.
SKIP: {
    skip 'Moo not installed', 18 unless eval { require Moo; 1 };
    require Module::CoreList;
    my $tdm = tempdir(CLEANUP => 1);
    mkpath("$tdm/lib");
    write_fixture("$tdm/hello.pl", <<'EOF');
package MyGreeter;
use Moo;

has name => (is => 'ro', default => sub { 'world' });

sub greet {
    my $self = shift;
    return "Hello, " . $self->name . "!\n";
}

package main;
print MyGreeter->new->greet;
# report every module loaded from outside the bundle (classes defined in
# the program itself point at the bundle)
# only .pm entries are modules: old perls also put AutoLoader files
# (auto/**/*.ix, *.al) and Config data (Config_git.pl) into %INC
END { print "INC $_ $INC{$_}\n" for grep { defined $INC{$_} && !ref $INC{$_} && $INC{$_} !~ m{^(?:/loader/|\(eval )} && $INC{$_} ne $0 && m{\.pm\z} } sort keys %INC }
EOF
    my $is_core = sub {
        (my $mod = shift) =~ s{/}{::}g;
        $mod =~ s/\.p[ml]\z//;
        return Module::CoreList::is_core($mod, undef, $]);
    };

    # copy exactly the non-core modules the program loads into the fatlib
    my $harvest = join ' ', shq($^X), shq("$tdm/hello.pl");
    my @loaded = map { /^INC (\S+) (\S+)$/ ? [$1, $2] : () } `$harvest`;
    for my $m (grep { !$is_core->($_->[0]) } @loaded) {
        my ($rel, $from) = @$m;
        (my $dir = "$tdm/fatlib/$rel") =~ s{/[^/]+\z}{};
        mkpath($dir);
        write_fixture("$tdm/fatlib/$rel", file_content($from));
    }

    for my $rename ('--rename-modules', '--no-rename-modules') {
        my ($out, $rc) = run_cli($rename, '-o', "$tdm/hello-packed",
            '--lib', "$tdm/lib", '--fatlib', "$tdm/fatlib", "$tdm/hello.pl");
        is $rc, 0, "Moo bundle builds ($rename)" or diag $out;
        # run without PERL5LIB, so only the bundle and core perl can be found
        local $ENV{PERL5LIB};
        local $ENV{PERL5OPT};
        my $packed = join ' ', shq($^X), shq("$tdm/hello-packed");
        my @run = `$packed 2>&1`;
        is $run[0], "Hello, world!\n", "Moo bundle runs ($rename)"
            or diag @run;
        my @outside = grep { !$is_core->($_) }
            map { /^INC (\S+) / ? $1 : () } @run;
        is_deeply \@outside, [], "Moo bundle loads nothing from outside ($rename)";
    }

    # Moo loads its generators the first time has() and new() run, so a
    # trace that only compiles the script misses them; --run catches them.
    # The full pipeline leaves Moose out: Moo only loads it when Moose is used
    my $generator = qr/"Method\/Generate\/Constructor\.pm"=>/;
    my ($out, $rc) = run_cli('pack', '--no-compress', '-o', "$tdm/hello-pack",
        '--lib', "$tdm/lib", "$tdm/hello.pl");
    is $rc, 0, 'Moo pack builds' or diag $out;
    my $c = file_content("$tdm/hello-pack");
    like $c, qr/"Moo\/sification\.pm"=>/, 'Moo pack bundles Moo';
    unlike $c, $generator, 'pack only bundles the modules the trace saw load';

    ($out, $rc) = run_cli('pack', '--whole-dists', '--no-compress',
        '-o', "$tdm/hello-pack", '--lib', "$tdm/lib", "$tdm/hello.pl");
    is $rc, 0, 'Moo pack --whole-dists builds' or diag $out;
    like file_content("$tdm/hello-pack"), $generator,
        '--whole-dists bundles all of Moo';

    ($out, $rc) = run_cli('pack', '--run', '--no-compress', '-o', "$tdm/hello-pack",
        '--lib', "$tdm/lib", "$tdm/hello.pl");
    is $rc, 0, 'Moo pack --run builds' or diag $out;
    like $out, qr/^Hello, world!$/m, '--run runs the script';
    $c = file_content("$tdm/hello-pack");
    like $c, $generator, '--run bundles modules loaded at runtime';
    unlike $c, qr/"(?:Moo\/HandleMoose|Moose|Class\/MOP)\.pm"=>/,
        'Moo pack leaves out Moo::HandleMoose and Moose';
    unlike $c, qr/"Class\/XSAccessor\.pm"=>/, '--run leaves out XS modules';
    local $ENV{PERL5LIB};
    local $ENV{PERL5OPT};
    my $pack_cmd = join ' ', shq($^X), shq("$tdm/hello-pack");
    my @run = `$pack_cmd 2>&1`;
    is $run[0], "Hello, world!\n", 'Moo pack --run runs' or diag @run;
    # the XS modules are left out on purpose, so they load from outside;
    # which ones Moo pulls in varies by perl (Class::XSAccessor, XString,
    # Devel::GlobalDestruction::XS, ...), so detect them like slimpack does
    require Config;
    my $is_xs = sub {
        (my $base = $_[0]) =~ s/\.pm\z//;
        (my $leaf = $base) =~ s{.*/}{};
        my $so = "auto/$base/$leaf.$Config::Config{dlext}";
        return scalar grep { !ref && -f "$_/$so" } @INC;
    };
    my @outside = grep { !$is_core->($_) && !$is_xs->($_) }
        map { /^INC (\S+) / ? $1 : () } @run;
    is_deeply \@outside, [], 'Moo pack --run loads only XS modules from outside';
}

# ── --target-perl: a module core on this perl but not on the target is
# bundled.  JSON::PP is core from perl 5.14.
SKIP: {
    skip 'JSON::PP not installed', 10 unless eval { require JSON::PP; 1 };
    require Module::CoreList;
    my $tdt = tempdir(CLEANUP => 1);
    write_fixture("$tdt/json.pl", "use JSON::PP;\nprint JSON::PP->new->encode([1]), \"\\n\";\n");
    my ($out, $rc) = run_cli('pack', '--no-compress', '-o', "$tdt/json-pack",
        '--lib', "$tdt/lib", "$tdt/json.pl");
    is $rc, 0, 'JSON::PP pack builds' or diag $out;
    # JSON::PP is only core from 5.14, so on an older perl it is rightly packed
    unlike file_content("$tdt/json-pack"), qr/"JSON\/PP\.pm"=>/,
        'a core module is left out'
        if Module::CoreList::is_core('JSON::PP', undef, $]);
    for my $v ('5.10', '5.010', 'v5.10.1') {
        ($out, $rc) = run_cli('pack', '--target-perl', $v, '--no-compress',
            '-o', "$tdt/json-pack", '--lib', "$tdt/lib", "$tdt/json.pl");
        is $rc, 0, "JSON::PP pack --target-perl $v builds" or diag $out;
        like file_content("$tdt/json-pack"), qr/"JSON\/PP\.pm"=>/,
            "--target-perl $v bundles a module that is not core there";
    }
    ($out, $rc) = run_cli('pack', '--target-perl', '5.1x', "$tdt/json.pl");
    isnt $rc, 0, '--target-perl rejects a bad version';
    like $out, qr/--target-perl wants a perl version/, '... and says why';
    my $cmd = join ' ', shq($^X), shq("$tdt/json-pack");
    is `$cmd`, "[1]\n", 'the JSON::PP bundle runs';
}

# ── gated, included and excluded modules.  Moo::HandleMoose is only bundled
#    when Moose is in the bundle anyway; fake modules stand in for both.
{
    my $tdg = tempdir(CLEANUP => 1);
    mkpath(["$tdg/lib/Moo", "$tdg/lib/Extra"]);
    write_fixture("$tdg/lib/Lazy.pm",
        "package Lazy;\nsub meta { require Moo::HandleMoose; }\n1;\n");
    write_fixture("$tdg/lib/Moo/HandleMoose.pm",
        "package Moo::HandleMoose;\nuse Moose ();\n1;\n");
    write_fixture("$tdg/lib/Moose.pm", "package Moose;\n1;\n");
    write_fixture("$tdg/lib/Extra/$_.pm", "package Extra::$_;\n1;\n")
        for qw(One Two);
    write_fixture("$tdg/lazy.pl", "use Lazy;\nprint qq{ok\\n};\n");
    write_fixture("$tdg/moose.pl", "use Lazy;\nuse Moose ();\nprint qq{ok\\n};\n");
    my $bundled = sub {
        my ($script, @opts) = @_;
        my ($out, $rc) = run_cli('--no-compress', @opts, '-o', "$tdg/packed",
            '--lib', "$tdg/lib", '--fatlib', "$tdg/fatlib", "$tdg/$script");
        is $rc, 0, "bundle $script @opts" or diag $out;
        my $c = file_content("$tdg/packed");
        return join ' ', sort map { (my $m = $_) =~ s{/}{::}g; $m } $c =~ /"([\w\/]+)\.pm"=>/g;
    };
    is $bundled->('lazy.pl'), 'Lazy', 'gated module left out without its gate';
    is $bundled->('moose.pl'), 'Lazy Moo::HandleMoose Moose',
        'gated module bundled when its gate is';
    is $bundled->('lazy.pl', '--include', 'Moo::HandleMoose'),
        'Lazy Moo::HandleMoose Moose', '--include overrides the gate';
    is $bundled->('lazy.pl', '--include', 'Extra::*'), 'Extra::One Extra::Two Lazy',
        '--include with a wildcard';
    is $bundled->('moose.pl', '--exclude', 'Moose'), 'Lazy',
        '--exclude drops the module and what is gated on it';
    is $bundled->('moose.pl', '--exclude', 'Moo*'), 'Lazy',
        '--exclude with a wildcard';
}

# ── sub names shared with code outside the bundle.  A bundled module defining
#    croak or canonpath must not drag Carp::croak, File::Spec->canonpath or a
#    qw() import from a non-bundled module through the rename.
{
    my $tdc = tempdir(CLEANUP => 1);
    mkpath(["$tdc/lib/App", "$tdc/fatlib"]);
    write_fixture("$tdc/lib/App/Collide.pm", <<'COLLIDE');
package App::Collide;
use strict; use warnings;
use Carp ();
use Carp qw(confess);
# the same names as Carp::croak and File::Spec->canonpath
sub croak     { return "local-croak" }
sub canonpath { return "local-canon" }
sub via_carp   { Carp::croak("kaboom") }
sub via_spec   { require File::Spec; return File::Spec->canonpath("a//b") }
sub via_import { confess "pow" }
1;
COLLIDE
    write_fixture("$tdc/boot.pl", <<'BOOT');
use lib 'lib';
use App::Collide;
print App::Collide::croak(), " ", App::Collide::canonpath(), "\n";
eval { App::Collide::via_carp() };   print(($@ =~ /kaboom/ ? "carp-ok" : "carp-bad: $@"), "\n");
print App::Collide::via_spec(), "\n";
eval { App::Collide::via_import() }; print(($@ =~ /pow/ ? "confess-ok" : "confess-bad: $@"), "\n");
BOOT
    my ($out, $rc) = run_cli('--rename-modules', '--no-compress',
        '-o', "$tdc/packed",
        '--lib', "$tdc/lib", '--fatlib', "$tdc/fatlib", "$tdc/boot.pl");
    is $rc, 0, 'collision bundle builds' or diag $out;
    my $c = file_content("$tdc/packed");
    like $c, qr/Carp::croak/,           'Carp::croak call kept verbatim';
    like $c, qr/File::Spec->canonpath/, 'File::Spec->canonpath kept verbatim';
    unlike $c, qr/sub via_carp\{/,      'locally resolved sub still renamed';
    require File::Spec;
    my $canon = File::Spec->canonpath('a//b');
    my $run = join ' ', shq($^X), shq("$tdc/packed");
    is join('', `$run 2>&1`),
        "local-croak local-canon\ncarp-ok\n$canon\nconfess-ok\n",
        'names shared with non-bundled code keep working';

    # --no-rename-subs really turns the sub rename off when bundling
    ($out, $rc) = run_cli('--rename-modules', '--no-rename-subs',
        '--no-compress', '-o', "$tdc/nrs",
        '--lib', "$tdc/lib", '--fatlib', "$tdc/fatlib", "$tdc/boot.pl");
    is $rc, 0, 'no-rename-subs bundle builds' or diag $out;
    like file_content("$tdc/nrs"), qr/sub via_carp\{/,
        '--no-rename-subs keeps every sub name';
    $run = join ' ', shq($^X), shq("$tdc/nrs");
    is join('', `$run 2>&1`),
        "local-croak local-canon\ncarp-ok\n$canon\nconfess-ok\n",
        'no-rename-subs bundle runs';
}

# ── --include bundles a module even when the building perl counts it as core
#    (an older target perl may lack it).
{
    my $tdi = tempdir(CLEANUP => 1);
    mkpath(["$tdi/lib", "$tdi/fatlib"]);
    write_fixture("$tdi/boot.pl", <<'BOOT');
use Text::Wrap ();
print Text::Wrap::wrap("", "", "hello world"), "\n";
BOOT
    my ($out, $rc) = run_cli('--no-compress', '--include', 'Text::Wrap',
        '-o', "$tdi/packed",
        '--lib', "$tdi/lib", '--fatlib', "$tdi/fatlib", "$tdi/boot.pl");
    is $rc, 0, '--include core bundle builds' or diag $out;
    like file_content("$tdi/packed"), qr/"Text\/Wrap\.pm"=>/,
        '--include bundles a core module';
    my $run = join ' ', shq($^X), shq("$tdi/packed");
    is join('', `$run 2>&1`), "hello world\n", '--include core bundle runs';
}

# ── a package global read through regex interpolation, in its own module and
#    qualified from the boot program.  Fatlib modules are verbatim by default,
#    which used to rename the `our` declaration but skip the interpolated
#    reads (Module::Runtime's $module_name_rx made every Moo bundle fail).
{
    my $tdr = tempdir(CLEANUP => 1);
    mkpath(["$tdr/lib", "$tdr/fatlib/App"]);
    write_fixture("$tdr/fatlib/App/RxC.pm", <<'RXC');
package App::RxC;
use strict; use warnings;
our $name_rx = qr/[A-Z_a-z]\w*/;
sub check { return $_[0] =~ /\A$name_rx\z/ ? "yes" : "no" }
1;
RXC
    write_fixture("$tdr/boot.pl", <<'BOOT');
use App::RxC;
my $anchored = qr/\A$App::RxC::name_rx\z/;
print App::RxC::check("Hello"), " ", App::RxC::check("9x"), " ",
      ("World" =~ $anchored ? "qual-ok" : "qual-bad"), "\n";
BOOT
    for my $rename ('--rename-modules', '--no-rename-modules') {
        my ($out, $rc) = run_cli($rename, '--no-compress', '-o', "$tdr/packed",
            '--lib', "$tdr/lib", '--fatlib', "$tdr/fatlib", "$tdr/boot.pl");
        is $rc, 0, "rx bundle builds ($rename)" or diag $out;
        my $run = join ' ', shq($^X), shq("$tdr/packed");
        is join('', `$run 2>&1`), "yes no qual-ok\n",
            "regex reads follow the global rename ($rename)";
    }

    # --no-rename-vars really leaves package variables alone
    my ($out, $rc) = run_cli('--no-rename-modules', '--no-rename-vars',
        '--no-compress', '-o', "$tdr/nrv",
        '--lib', "$tdr/lib", '--fatlib', "$tdr/fatlib", "$tdr/boot.pl");
    is $rc, 0, 'no-rename-vars rx bundle builds' or diag $out;
    like file_content("$tdr/nrv"), qr/our\$name_rx=/,
        '--no-rename-vars keeps the our declaration';
    my $run = join ' ', shq($^X), shq("$tdr/nrv");
    is join('', `$run 2>&1`), "yes no qual-ok\n", 'no-rename-vars rx bundle runs';
}

# ── each module's __FILE__ is its original path next to the bundle, so a
#    module that reads files beside itself (like Mojo::Util's
#    resources/html_entities.txt) finds them there, and errors name it.
{
    my $tdf = tempdir(CLEANUP => 1);
    mkpath(["$tdf/lib", "$tdf/fatlib/App/Res", "$tdf/out/App/Res/resources"]);
    write_fixture("$tdf/fatlib/App/Res/Reader.pm", <<'RES');
package App::Res::Reader;
use strict; use warnings;
use File::Basename qw(dirname);
sub read_it {
    my $path = dirname(__FILE__) . '/resources/data.txt';
    open my $fh, '<', $path or return "missing $path";
    my $line = <$fh>;
    chomp $line;
    return $line;
}
sub file { return __FILE__ }
1;
RES
    write_fixture("$tdf/out/App/Res/resources/data.txt", "from beside\n");
    write_fixture("$tdf/boot.pl", <<'BOOT');
use App::Res::Reader;
print App::Res::Reader::read_it(), "\n";
print App::Res::Reader::file(), "\n";
print __FILE__, "\n";
BOOT
    for my $opts (['--rename-modules'], ['--no-rename-modules'],
                  ['--rename-modules', '--no-compress']) {
        my ($out, $rc) = run_cli(@$opts, '-o', "$tdf/out/packed",
            '--lib', "$tdf/lib", '--fatlib', "$tdf/fatlib", "$tdf/boot.pl");
        is $rc, 0, "resource bundle builds (@$opts)" or diag $out;
        my $run = join ' ', shq($^X), shq("$tdf/out/packed");
        is join('', `$run 2>&1`), "from beside\n$tdf/out/App/Res/Reader.pm\n$tdf/out/packed\n",
            "__FILE__ is the original path next to the bundle, and the bundle in the boot program (@$opts)";
    }
}

# ── --progress prints each step and the sizes; -q turns it off
{
    my $tdp = tempdir(CLEANUP => 1);
    mkpath(["$tdp/lib/App", "$tdp/fatlib"]);
    write_fixture("$tdp/lib/App/P.pm", "package App::P;\n# comment\nsub hi { 'hi' }\n1;\n");
    write_fixture("$tdp/boot.pl", "use App::P;\nprint App::P::hi(), \"\\n\";\n");
    my @args = ('-o', "$tdp/packed", '--lib', "$tdp/lib", '--fatlib', "$tdp/fatlib", "$tdp/boot.pl");
    my ($out, $rc) = run_cli('--progress', @args);
    is $rc, 0, '--progress bundle builds' or diag $out;
    like $out, qr/^slimpack: found 1 module to bundle$/m, '--progress: module count';
    like $out, qr/^slimpack: 1 module and the script: \d+ bytes of source$/m, '--progress: source size';
    like $out, qr/^slimpack: minified: \d+ bytes$/m, '--progress: minified size';
    like $out, qr/^slimpack: compressed: \d+ bytes$/m, '--progress: compressed size';
    like $out, qr/^slimpack: wrote \Q$tdp\E\/packed \(\d+ bytes\) with the loading code$/m, '--progress: output size';
    unlike $out, qr/\e\[K/, 'no terminal codes when STDERR is not a terminal';
    ($out, $rc) = run_cli('--progress', '-q', @args);
    is $out, '', '-q silences --progress';
}

# ── a fully qualified &Pkg::sub() call follows the module rename; the
#    qualifier used to keep the old package name, with and without
#    --rename-subs (gh#4).
{
    my $tdq = tempdir(CLEANUP => 1);
    mkpath(["$tdq/lib/Foo", "$tdq/fatlib"]);
    write_fixture("$tdq/lib/Foo/Util.pm", <<'UTIL');
package Foo::Util;
sub shout { uc $_[0] }
1;
UTIL
    write_fixture("$tdq/boot.pl", <<'BOOT');
use Foo::Util;
my $ref = \&Foo::Util::shout;
print &Foo::Util::shout('ok'), " ", $ref->('ref'), "\n";
BOOT
    for my $opts (['--rename-modules'],
                  ['--rename-modules', '--no-rename-subs']) {
        my ($out, $rc) = run_cli(@$opts, '--no-compress', '-o', "$tdq/packed",
            '--lib', "$tdq/lib", '--fatlib', "$tdq/fatlib", "$tdq/boot.pl");
        is $rc, 0, "qualified &-call bundle builds (@$opts)" or diag $out;
        unlike file_content("$tdq/packed"), qr/&Foo::Util::/,
            "qualified &-call follows the module rename (@$opts)";
        my $run = join ' ', shq($^X), shq("$tdq/packed");
        is join('', `$run 2>&1`), "OK REF\n",
            "qualified &-call bundle runs (@$opts)";
    }
}

# ── --include is for modules loaded by a name built at run time: they come
#    from @INC (the trace never sees them load, --bundle-lib-all only scans
#    --lib) and keep their package names through --rename-modules (gh#1, gh#2).
{
    my $tdd = tempdir(CLEANUP => 1);
    mkpath(["$tdd/lib", "$tdd/fatlib", "$tdd/inc/App/DynMod"]);
    write_fixture("$tdd/inc/App/DynMod.pm", <<'DYN');
package App::DynMod;
use App::DynMod::Helper;
sub speak { "spoke-" . App::DynMod::Helper::aid() }
1;
DYN
    write_fixture("$tdd/inc/App/DynMod/Helper.pm", <<'HELPER');
package App::DynMod::Helper;
sub aid { "helped" }
1;
HELPER
    write_fixture("$tdd/boot.pl", <<'BOOT');
my $m = "App::" . "DynMod";
eval "require $m; 1" or die $@;
print $m->speak, "\n";
BOOT
    require Config;
    local $ENV{PERL5LIB} = join $Config::Config{path_sep},
        "$tdd/inc", (defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : ());
    for my $opts (['pack', '--rename-modules'],
                  ['pack', '--rename-modules', '--whole-dists'],
                  ['--rename-modules', '--bundle-lib-all']) {
        my ($out, $rc) = run_cli(@$opts, '--include', 'App::DynMod',
            '--no-compress', '-o', "$tdd/packed",
            '--lib', "$tdd/lib", '--fatlib', "$tdd/fatlib", "$tdd/boot.pl");
        is $rc, 0, "--include dynamic-name bundle builds (@$opts)" or diag $out;
        my $c = file_content("$tdd/packed");
        like $c, qr/"App\/DynMod\.pm"=>/,
            "--include module keeps its name in the bundle (@$opts)";
        like $c, qr/"App\/DynMod\/Helper\.pm"=>/,
            "what the included module loads comes along (@$opts)";
        my $run = join ' ', shq($^X), shq("$tdd/packed");
        my $got;
        {
            local $ENV{PERL5LIB};
            $got = join '', `$run 2>&1`;
        }
        is $got, "spoke-helped\n", "dynamic require finds it (@$opts)";
    }
}

# ── a method called via SUPER:: keeps its name under --rename-subs; the
#    definition was renamed while the SUPER:: call site was not, so the
#    bundle died with "Can't locate object method" (Curses::UI's
#    $this->SUPER::event_onfocus).  A ->Pkg::meth call follows the rename.
{
    my $tds = tempdir(CLEANUP => 1);
    mkpath(["$tds/lib/My", "$tds/fatlib"]);
    write_fixture("$tds/lib/My/Widget.pm", <<'WIDGET');
package My::Widget;
sub new { bless {}, shift }
sub event_onfocus()
{
    my $this = shift;
    $this->{focused} = 1;
    return $this;
}
sub event_onblur()
{
    my $this = shift;
    $this->{focused} = 0;
    return $this;
}
1;
WIDGET
    write_fixture("$tds/lib/My/Container.pm", <<'CONTAINER');
package My::Container;
use My::Widget;
our @ISA = ('My::Widget');
sub focus
{
    my $this = shift;
    $this->event_onfocus;
    return $this;
}
sub event_onfocus()
{
    my $this = shift;
    $this->SUPER::event_onfocus;
    $this->{container_focused} = 1;
    return $this;
}
1;
CONTAINER
    write_fixture("$tds/boot.pl", <<'BOOT');
use My::Container;
my $c = My::Container->new;
$c->focus;
$c->My::Widget::event_onblur;
print "$c->{focused} $c->{container_focused}\n";
BOOT
    my ($out, $rc) = run_cli('--rename-modules', '--no-compress',
        '-o', "$tds/packed",
        '--lib', "$tds/lib", '--fatlib', "$tds/fatlib", "$tds/boot.pl");
    is $rc, 0, 'SUPER:: bundle builds' or diag $out;
    my $c = file_content("$tds/packed");
    like $c, qr/SUPER::event_onfocus/, 'SUPER::-called method keeps its name';
    unlike $c, qr/event_onblur/,
        'a ->Pkg::meth call follows the sub rename with its definition';
    my $run = join ' ', shq($^X), shq("$tds/packed");
    is join('', `$run 2>&1`), "0 1\n", 'SUPER:: bundle runs';
}

# ── a module from --lib goes into the bundle once.  The pack step also
#    copied --lib modules into its temp fatlib, and the bundle step takes
#    everything in the fatlib plus the --lib copies the dependency walk
#    finds, so each appeared twice.  A --lib module the trace saw load at
#    run time must still make it in, now by name instead of by fatlib copy.
{
    my $tdu = tempdir(CLEANUP => 1);
    mkpath(["$tdu/lib/My", "$tdu/inc/Ext", "$tdu/fatlib"]);
    write_fixture("$tdu/lib/My/App.pm", <<'APP');
package My::App;
use My::Deep;
sub hi { "hi-" . My::Deep::d() }
1;
APP
    write_fixture("$tdu/lib/My/Deep.pm", <<'DEEP');
package My::Deep;
sub d { "deep" }
1;
DEEP
    write_fixture("$tdu/lib/My/Track.pm", <<'TRACK');
package My::Track;
use Ext::Help;
sub t { "t-" . Ext::Help::h() }
1;
TRACK
    write_fixture("$tdu/inc/Ext/Help.pm", <<'HELP');
package Ext::Help;
sub h { "ext" }
1;
HELP
    write_fixture("$tdu/boot.pl", <<'BOOT');
use My::App;
my $m = "My::" . "Track";
eval "require $m; 1" or die $@;
print My::App::hi(), " ", My::Track::t(), "\n";
BOOT
    require Config;
    local $ENV{PERL5LIB} = join $Config::Config{path_sep},
        "$tdu/inc", (defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : ());
    for my $opts (['pack', '--include', 'My::Track'],
                  ['pack', '--whole-dists', '--include', 'My::Track'],
                  ['pack', '--run']) {
        my ($out, $rc) = run_cli(@$opts, '--no-rename-modules',
            '--no-compress', '-o', "$tdu/packed",
            '--lib', "$tdu/lib", '--fatlib', "$tdu/fatlib", "$tdu/boot.pl");
        is $rc, 0, "--lib dedup bundle builds (@$opts)" or diag $out;
        my $c = file_content("$tdu/packed");
        for my $m ('My/App.pm', 'My/Deep.pm', 'My/Track.pm', 'Ext/Help.pm') {
            my @hits = $c =~ /"\Q$m\E"=>/g;
            is scalar @hits, 1, "$m is in the bundle exactly once (@$opts)";
        }
        my $run = join ' ', shq($^X), shq("$tdu/packed");
        my $got;
        {
            local $ENV{PERL5LIB};
            $got = join '', `$run 2>&1`;
        }
        is $got, "hi-deep t-ext\n", "deduped bundle runs (@$opts)";
    }
}

done_testing;
