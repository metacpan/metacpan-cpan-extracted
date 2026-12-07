package NativeProbe;
use strict;
use warnings;
use Cwd qw(abs_path getcwd);
use File::Copy qw(copy);
use File::Spec;
use File::Temp qw(tempdir);
use ExtUtils::CBuilder;
use ExtUtils::CppGuess;
use Text::ParseWords qw(shellwords);

# Run in a child executable so a broken system library cannot crash Perl.
sub run {
    my ($source, $cflags, $libs) = @_;
    $source = abs_path($source) or die "Missing SVG probe source";
    my $dir = tempdir(CLEANUP => 1);
    copy($source, "$dir/probe.cpp") or die "Copy SVG probe: $!";
    my $old = getcwd();
    chdir $dir or die $!;
    my $ok = eval {
        my %cpp = ExtUtils::CppGuess->new->module_build_options;
        my $builder = ExtUtils::CBuilder->new(quiet => 1, config => $cpp{config});
        my $obj = $builder->compile(source => 'probe.cpp', extra_compiler_flags => [
            shellwords($cpp{extra_compiler_flags} // ''), shellwords($cflags),
        ]);
        my $exe = $builder->link_executable(objects => $obj, extra_linker_flags => [
            shellwords($libs), shellwords($cpp{extra_linker_flags} // ''),
        ]);
        system(File::Spec->rel2abs($exe)) == 0 or die "SVG ownership executable failed (status $?)\n";
        1;
    };
    my $error = $@;
    chdir $old or die $!;
    die $error unless $ok;
    return 1;
}
1;
