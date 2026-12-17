#!/usr/bin/perl
# A renamed method must not take a name that a package imports from a module
# left out of the bundle. Curses exports nl and many other short names into
# every Curses::UI package without the bundle ever spelling them out; with
# --rename-subs a Curses::UI::Widget method became nl, and calling it on a
# Container found Container's imported Curses::nl first:
# "Curses function 'nl' called with too many arguments".
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);
use File::Path qw(mkpath);
use Config;
use Cwd;

use lib "$FindBin::Bin/lib";
use ShellQuote qw(shq);

my $LIB = "$FindBin::Bin/../lib";
my $CLI = "$FindBin::Bin/../bin/slimpack";

sub write_fixture {
    my ($path, $content) = @_;
    open my $fh, '>', $path or die "Cannot write $path: $!";
    print {$fh} $content;
    close $fh;
}

my $td = tempdir(CLEANUP => 1);
mkpath(["$td/lib", "$td/ext", "$td/run"]);

# Stands in for Curses: not bundled, and exports a short name by default.
write_fixture("$td/ext/Ex.pm", <<'MOD');
package Ex;
use Exporter 'import';
our @EXPORT = ('a');
sub a { 'Ex::a' }
1;
MOD

write_fixture("$td/lib/Base.pm", <<'MOD');
package Base;
sub new { bless {}, shift }
sub greet { 'hello' }
1;
MOD

# Inherits greet, and imports Ex's a into its own package.
write_fixture("$td/lib/Child.pm", <<'MOD');
package Child;
use parent -norequire, 'Base';
use Ex;
1;
MOD

write_fixture("$td/script.pl", <<'SCRIPT');
use Base;
use Child;
print Child->new->greet, "\n";
SCRIPT

my $out_file = "$td/run/packed.pl";
my $cmd = join ' ', map { shq($_) } $^X, "-I$LIB", $CLI, 'pack', '-q',
    '--lib', "$td/lib", '--exclude', 'Ex', '-o', $out_file, '--', "$td/script.pl";
my $out = do { local $ENV{PERL5LIB} = join $Config{path_sep}, "$td/lib", "$td/ext", $ENV{PERL5LIB} // (); `$cmd 2>&1` };
is $? >> 8, 0, 'packs' or diag $out;

# Run from elsewhere, with only the left-out module on @INC.
my $run = join ' ', map { shq($_) } $^X, "-I$td/ext", $out_file;
my $cwd = getcwd();
chdir "$td/run" or die "chdir $td/run: $!";
my $got = do { local $ENV{PERL5LIB}; `$run 2>&1` };
chdir $cwd or die "chdir $cwd: $!";
is $got, "hello\n", 'a method renamed under --rename-subs keeps working where its class imports a short name';

done_testing;
