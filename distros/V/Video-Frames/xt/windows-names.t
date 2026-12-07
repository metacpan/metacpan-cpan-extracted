#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Find ();
use File::Spec ();
use File::Temp ();

# The headers of Windows, which perl.h takes there, make macros of three
# ordinary words: far and near, which they leave as nothing, and small,
# which they leave as char. A variable or a member with such a name
# compiles everywhere else and does not compile there.
#
# Three things are held. The binding compiles with the three words made
# macros as Windows makes them. The same macros do spoil a variable named
# far, so that the first of those is known to be a test. And none of the
# three is a word of any header here or of any source that takes
# windows.h, nor is one of the three that the time.h of mingw takes a
# word of the binding.

my ($binding) = glob '*.xs';
plan skip_all => "run from the dist's own directory: no binding and no include" unless defined $binding && -d 'include' && -d 'src';
plan skip_all => 'no Makefile: perl Makefile.PL first' unless -f 'Makefile';
plan skip_all => 'no compiler recorded in Config' unless $Config{cc};

my $core    = File::Spec->catdir($Config{archlibexp}, 'CORE');
my $xsubpp  = File::Spec->catfile($Config{privlibexp}, 'ExtUtils', 'xsubpp');
my $typemap = File::Spec->catfile($Config{privlibexp}, 'ExtUtils', 'typemap');
plan skip_all => "no perl headers: no $core" unless -f File::Spec->catfile($core, 'perl.h');
plan skip_all => "no xsubpp: no $xsubpp" unless -f $xsubpp && -f $typemap;

sub slurp { my ($path) = @_; open my $in, '<', $path or die "cannot read $path: $!"; local $/; return scalar <$in> }

my ($inc) = slurp('Makefile') =~ /^INC = (.*)$/m;
plan skip_all => 'the Makefile has no line of INC' unless defined $inc;

my $dir = File::Temp::tempdir(CLEANUP => 1);
my @windows = ('-Dfar=', '-Dnear=', '-Dsmall=char');
my $perl = "#include \"EXTERN.h\"\n#include \"perl.h\"\n#include \"XSUB.h\"\n";

sub written {
    my ($name, $body) = @_;
    my $c = File::Spec->catfile($dir, $name);
    open my $out, '>', $c or die "cannot write $c: $!";
    print {$out} $body;
    close $out or die "cannot write $c: $!";
    return $c;
}

sub compiled {
    my ($c, @more) = @_;
    my $o = File::Spec->catfile($dir, 'made' . ($Config{obj_ext} || '.o'));
    my $log = `$Config{cc} -c @more $inc -I"$core" $Config{ccflags} -DVERSION=\\"0\\" -DXS_VERSION=\\"0\\" -o "$o" "$c" 2>&1`;
    return ($? == 0, $log);
}

my $c = written('binding.c', scalar `"$^X" "$xsubpp" -typemap "$typemap" "$binding" 2>/dev/null`);
plan skip_all => "xsubpp made nothing of $binding" unless -s $c;
my ($ok, $log) = compiled($c);
plan skip_all => 'the binding does not compile here as it stands' unless $ok;
($ok, $log) = compiled(written('perl.c', $perl), @windows);
plan skip_all => "the headers of this system use the three words themselves" unless $ok;

($ok, $log) = compiled($c, @windows);
ok($ok, "$binding and all it includes compile with far, near and small made macros as Windows makes them") or diag(substr $log, 0, 2000);
# The control: the same macros and a variable named far.
($ok, $log) = compiled(written('control.c', "${perl}double f(void) { double far = 0; far += 1; return far; }\n"), @windows);
ok(!$ok, 'the same macros spoil a variable named far, so that is a test');

sub words {
    my ($path, @of) = @_;
    my $text = slurp($path);
    $text =~ s{/\*.*?\*/}{}gs;
    $text =~ s{"(?:\\.|[^"\\\n])*"}{""}g;
    return map { "$path: $_" } grep { $text =~ /\b\Q$_\E\b/ } @of;
}

my @headers;
File::Find::find({ no_chdir => 1, wanted => sub { push @headers, $_ if /\.h\z/ } }, 'include');
my @taking = grep { slurp($_) =~ /<windows\.h>/ } sort glob 'src/*.c';
cmp_ok(scalar @headers, '>=', 1, scalar(@headers) . ' headers under include and ' . scalar(@taking) . ' sources that take windows.h are read');
is_deeply([ map { words($_, qw(far near small)) } sort(@headers), @taking ], [], 'and none of them has far, near or small for a word');
my @bound = ($binding, sort glob 'xs/*.xs');
is_deeply([ map { words($_, qw(far near small tzname timezone daylight)) } @bound ], [],
    'nor have the ' . scalar(@bound) . ' files of the binding, nor tzname, timezone or daylight, which the time.h of mingw takes');

done_testing;
