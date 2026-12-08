#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Cwd ();
use File::Path ();
use File::Spec;
use File::Temp ();
use Image::Pixels qw(decode encode);

# The documentation shows the whole of another extension that asks for pixels
# from C: a Makefile.PL and a Module.xs. Both are taken out of the POD here,
# as they are printed there, and built as a stranger would build them, so
# that what is shown is known to compile and to do what is said of it.
# t/60-abi.t holds the table itself. This holds the words about it.

plan skip_all => 'this perl loads no extension at run time' unless $Config{usedl};
plan skip_all => 'there is no make to build with' unless $Config{make};
plan skip_all => 'ExtUtils::Configure is not here' unless eval { require ExtUtils::Configure; 1 };

sub slurp {
    my ($path) = @_;
    open my $in, '<', $path or die "cannot read $path: $!";
    local $/;
    my $text = <$in>;
    close $in;
    return $text;
}

sub spit {
    my ($path, $text) = @_;
    open my $out, '>', $path or die "cannot write $path: $!";
    print {$out} $text;
    close $out or die "cannot write $path: $!";
}

my ($section) = slurp('lib/Image/Pixels.pm') =~ /^=head1 CALLING FROM C\n(.*?)^=head1 /ms;
ok(defined $section, 'the documentation has a section on calling from C') or BAIL_OUT('no such section');

# The blocks of code in it: each a run of lines that are indented, with the
# empty lines between them.
my @blocks;
{
    my $block = '';
    for my $line (split /^/, $section) {
        if ($line =~ /^    / || ($line =~ /^\s*$/ && length $block)) {
            $block .= $line;
            next;
        }
        push @blocks, $block if length $block;
        $block = '';
    }
    push @blocks, $block if length $block;
    for my $text (@blocks) {
        $text =~ s/^    //mg;
        $text =~ s/\s+\z/\n/;
    }
}
my ($makefile) = grep { /WriteMakefile/ } @blocks;
my ($xs)       = grep { /^MODULE = My::Module/m } @blocks;
ok(defined $makefile && defined $xs, 'which shows a Makefile.PL and the whole of a Module.xs') or BAIL_OUT('they are not there');
like($makefile, qr/^use ExtUtils::Configure;$/m, 'the Makefile.PL is written through ExtUtils::Configure');
like($makefile, qr/uses\s*=>\s*\{\s*'Image::Pixels'\s*=>/, 'and names this module to it and nothing else of it');
my @asked = $makefile =~ /'Image::Pixels'\s*=>\s*'([\d.]+)'/g;
is(scalar @asked, 1, 'asking for a version of it once, which is asked for both to configure and to run');
is_deeply([ grep { !eval { Image::Pixels->VERSION($_); 1 } } @asked ], [], 'which this version is, or is after');
like($xs, qr/^#include "imgpix_abi\.h"$/m, 'the Module.xs includes the one header that is installed');
unlike($xs, qr/imgpix\//, 'and none that is not');

# Built beside the tests, where what is built can be loaded from, in a
# directory that the clean target and MANIFEST.SKIP already know of.
my $build = File::Temp::tempdir('abi-build-XXXXXX', DIR => Cwd::abs_path('t'), CLEANUP => 1);
File::Path::mkpath(File::Spec->catdir($build, 'lib', 'My'));
spit(File::Spec->catfile($build, 'Makefile.PL'), $makefile);
spit(File::Spec->catfile($build, 'Module.xs'), $xs);
spit(File::Spec->catfile($build, 'lib', 'My', 'Module.pm'), <<'MODULE');
package My::Module;
use strict;
use warnings;
our $VERSION = '0.01';
require XSLoader;
XSLoader::load('My::Module', $VERSION);
1;

__END__

=head1 NAME

My::Module - counts the clear pixels of a picture

=cut
MODULE

my $log = '';
{
    local %ENV = %ENV;
    delete @ENV{qw(MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES)};
    $ENV{PERL5LIB} = join $Config{path_sep}, map { File::Spec->rel2abs($_) } grep { !ref && -d } @INC;
    $ENV{PERL_MM_USE_DEFAULT} = 1;
    my $back = Cwd::getcwd();
    chdir $build or die "cannot enter $build: $!";
    $log = `"$^X" Makefile.PL 2>&1`;
    $log .= `"$Config{make}" 2>&1` if $? == 0;
    my $status = $?;
    chdir $back or die "cannot return to $back: $!";
    is($status, 0, 'the two of them configure and build, beside a module file that does no more than load what is built and say its name') or do {
        diag($log);
        done_testing;
        exit;
    };
}
unlike($log, qr/warning:/i, 'without a warning from the compiler') or diag($log);
unlike($log, qr/prerequisite.*not found/i, 'and with the prerequisite it names found');

unshift @INC, File::Spec->catdir($build, 'blib', 'arch'), File::Spec->catdir($build, 'blib', 'lib');
ok(eval { require My::Module; 1 }, 'what was built loads, asking for the table as the documentation says to')
    or do { diag($@); done_testing; exit };

# A picture of six pixels, two of them wholly clear and one of them partly.
my $picture = {
    width  => 3,
    height => 2,
    rgba   => pack('C*', 255, 0, 0, 255,  0, 255, 0, 0,  0, 0, 255, 100,
                         9, 9, 9, 0,      1, 2, 3, 255,  250, 250, 250, 255),
};
sub clear_in {
    my ($bytes) = @_;
    my $drawn = decode($bytes) or return;
    return scalar grep { $_ == 0 } unpack '(x3C)*', $drawn->{rgba};
}

my %written = map { $_ => encode($picture, format => $_) } qw(png bmp webp gif jpeg);
is(My::Module::clear_pixels($written{png}), 2, 'its one function counts the two pixels of a PNG that are wholly clear');
for my $kind (qw(bmp webp gif jpeg)) {
    is(My::Module::clear_pixels($written{$kind}), clear_in($written{$kind}), "and as many of a \U$kind\E as this module's own function draws clear");
}
is(clear_in($written{gif}), 3, 'three of them in the GIF, where a pixel under half solid is clear');
is(clear_in($written{jpeg}), 0, 'and none in the JPEG, which has no clear pixel');
is(My::Module::clear_pixels('not a picture'), undef, 'bytes that are no picture are answered with undef, as the function shown says');
is(My::Module::clear_pixels(substr $written{png}, 0, length($written{png}) - 9), undef, 'and so is a picture that was cut short');

done_testing;
