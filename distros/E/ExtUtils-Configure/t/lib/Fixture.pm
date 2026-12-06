package Fixture;

use strict;
use warnings;

use Cwd ();
use File::Basename ();
use File::Path ();
use File::Spec ();
use File::Temp ();

our @KEPT;

BEGIN { delete @ENV{qw(PERL_MM_OPT PERL_MB_OPT MAKEFLAGS MFLAGS MAKEOVERRIDES MAKELEVEL)} }

sub dist {
    my (%files) = @_;
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    push @KEPT, $dir;
    for my $path (sort keys %files) {
        write_file(File::Spec->catfile($dir, split m{/}, $path), $files{$path});
    }
    return Cwd::abs_path($dir);
}

sub write_file {
    my ($path, $text) = @_;
    File::Path::mkpath(File::Basename::dirname($path));
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $text;
    close $fh or die "cannot close $path: $!";
    return $path;
}

sub read_file {
    my ($path) = @_;
    open my $fh, '<', $path or die "cannot read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text;
}

sub in_dir {
    my ($dir, $code) = @_;
    my $back = Cwd::getcwd();
    chdir $dir or die "cannot chdir $dir: $!";
    my @got = eval { $code->() };
    my $error = $@;
    chdir $back or die "cannot chdir $back: $!";
    die $error if $error;
    return wantarray ? @got : $got[0];
}

sub quietly {
    my ($code) = @_;
    my $catch = File::Temp->new;
    open my $out, '>&', \*STDOUT or die "cannot dup STDOUT: $!";
    open my $err, '>&', \*STDERR or die "cannot dup STDERR: $!";
    open STDOUT, '>', $catch->filename or die "cannot catch STDOUT: $!";
    open STDERR, '>>', $catch->filename or die "cannot catch STDERR: $!";
    my @got = eval { $code->() };
    my $error = $@;
    close STDOUT;
    close STDERR;
    open STDOUT, '>&', $out or die "cannot restore STDOUT: $!";
    open STDERR, '>&', $err or die "cannot restore STDERR: $!";
    my $said = read_file($catch->filename);
    die $error if $error;
    return ($said, @got);
}

sub module {
    my ($package, $version) = @_;
    return "package $package;\nuse strict;\nuse warnings;\nour \$VERSION = '$version';\n1;\n"
         . "__END__\n\n=head1 NAME\n\n$package - a fixture\n\n=cut\n";
}

sub child {
    my ($dir, $code) = @_;
    my $catch = File::Temp->new;
    my $pid = fork;
    die "cannot fork: $!" unless defined $pid;
    if (!$pid) {
        open STDOUT, '>', $catch->filename or die;
        open STDERR, '>>', $catch->filename or die;
        chdir $dir or die;
        eval { $code->(); 1 } or do { print STDERR $@; exit 9 };
        exit 7;
    }
    waitpid $pid, 0;
    return ($? >> 8, read_file($catch->filename));
}

sub macro {
    my ($makefile, $name) = @_;
    my @values = $makefile =~ /^\Q$name\E[ \t]*=[ \t]*(.*)$/mg;
    return @values;
}

sub xs_dist {
    my (%more) = @_;
    return dist(
        'lib/Some/Dist.pm' => "package Some::Dist;\nuse strict;\nuse warnings;\nour \$VERSION = '0.01';\n"
            . "require XSLoader;\nXSLoader::load('Some::Dist', \$VERSION);\n1;\n",
        'Dist.xs' => "#include \"EXTERN.h\"\n#include \"perl.h\"\n#include \"XSUB.h\"\n#include \"engine.h\"\n\n"
            . "MODULE = Some::Dist  PACKAGE = Some::Dist\n\nint\nanswer()\n    CODE:\n"
            . "        RETVAL = engine_a() + engine_b();\n    OUTPUT:\n        RETVAL\n",
        'include/engine.h' => "#ifndef ENGINE_H\n#define ENGINE_H\n#define ENGINE_BASE 40\n"
            . "int engine_a(void);\nint engine_b(void);\n#endif\n",
        'src/a.c' => "#include \"engine.h\"\n#ifndef ENGINE_EXTRA\n#define ENGINE_EXTRA 0\n#endif\n"
            . "int engine_a(void) { return ENGINE_BASE + ENGINE_EXTRA; }\n",
        'src/b.c' => "#include \"engine.h\"\nint engine_b(void) { return 2; }\n",
        'MANIFEST'    => "MANIFEST\n",
        'Makefile.PL' => "1;\n",
        %more,
    );
}

sub configure {
    my ($dir, @args) = @_;
    require ExtUtils::Configure;
    return in_dir($dir, sub {
        my ($said) = quietly(sub { ExtUtils::Configure::WriteMakefile(@args) });
        return $said;
    });
}

sub make {
    my ($dir, @targets) = @_;
    require Config;
    my $make = $Config::Config{make} || 'make';
    my $said = in_dir($dir, sub { return scalar `$make @targets 2>&1` });
    return ($? >> 8, $said);
}

sub install {
    my ($dir, $prefix) = @_;
    require Config;
    require File::Copy;
    require File::Find;
    my %into = (
        "$dir/blib/lib"  => "$prefix/lib/perl5",
        "$dir/blib/arch" => "$prefix/lib/perl5/$Config::Config{archname}",
    );
    my $copied = 0;
    for my $from (sort keys %into) {
        next unless -d $from;
        File::Find::find({
            no_chdir => 1,
            wanted   => sub {
                return unless -f $_ && $_ !~ m{/\.exists\z};
                (my $rest = $_) =~ s{\A\Q$from\E/}{};
                my $to = "$into{$from}/$rest";
                File::Path::mkpath(File::Basename::dirname($to));
                File::Copy::copy($_, $to) or die "cannot copy $_ to $to: $!";
                chmod((stat $_)[2] & 07777, $to) or die "cannot set the mode of $to: $!";
                $copied++;
            },
        }, $from);
    }
    return $copied;
}

sub slashed {
    my ($path) = @_;
    return $path unless defined $path;
    $path =~ tr{\\}{/};
    return $path;
}

sub answer {
    my ($dir) = @_;
    my $said = in_dir($dir, sub { return scalar `"$^X" -Mblib -MSome::Dist -e "print Some::Dist::answer()" 2>&1` });
    return $said;
}

sub provider_dist {
    my (%more) = @_;
    return dist(
        'lib/Prov/Thing.pm' => "package Prov::Thing;\nuse strict;\nuse warnings;\nour \$VERSION = '0.05';\n"
            . "require XSLoader;\nXSLoader::load('Prov::Thing', \$VERSION);\n1;\n",
        'Thing.xs' => "#include \"EXTERN.h\"\n#include \"perl.h\"\n#include \"XSUB.h\"\n#include \"prov_abi.h\"\n\n"
            . "static int prov_answer(void) { return 42; }\n"
            . "static const prov_abi PROV_ABI = { PROV_ABI_VERSION, prov_answer };\n\n"
            . "MODULE = Prov::Thing  PACKAGE = Prov::Thing\n\nUV\n_abi_ptr()\n    CODE:\n"
            . "        RETVAL = PTR2UV(&PROV_ABI);\n    OUTPUT:\n        RETVAL\n",
        'include/prov_abi.h' => "#ifndef PROV_ABI_H\n#define PROV_ABI_H\n#define PROV_ABI_VERSION 1\n"
            . "typedef struct { int abi_version; int (*answer)(void); } prov_abi;\n#endif\n",
        'MANIFEST'    => "MANIFEST\n",
        'Makefile.PL' => "1;\n",
        %more,
    );
}

sub consumer_dist {
    my (%more) = @_;
    return dist(
        'lib/Cons/Thing.pm' => "package Cons::Thing;\nuse strict;\nuse warnings;\nour \$VERSION = '0.01';\n"
            . "require XSLoader;\nXSLoader::load('Cons::Thing', \$VERSION);\n1;\n",
        'Thing.xs' => "#include \"EXTERN.h\"\n#include \"perl.h\"\n#include \"XSUB.h\"\n#include \"prov_abi.h\"\n\n"
            . "MODULE = Cons::Thing  PACKAGE = Cons::Thing\n\nint\nthrough(address)\n        UV address\n    CODE:\n"
            . "        RETVAL = (INT2PTR(const prov_abi *, address))->answer();\n    OUTPUT:\n        RETVAL\n",
        'MANIFEST'    => "MANIFEST\n",
        'Makefile.PL' => "1;\n",
        %more,
    );
}

sub files_pm {
    my ($name, %given) = @_;
    (my $path = $name) =~ s{::}{/}g;
    my $deps = join ', ', map {"'$_'"} @{ $given{deps} || [] };
    my $inc  = defined $given{inc} ? $given{inc} : '';
    my $libs = defined $given{libs} ? $given{libs} : '';
    return <<"PM";
package ${name}::Install::Files;

\$self = {
          'deps' => [$deps],
          'inc' => '$inc',
          'libs' => '$libs',
          'typemaps' => []
        };

\@deps = \@{ \$self->{deps} };
\@typemaps = \@{ \$self->{typemaps} };
\$libs = \$self->{libs};
\$inc = \$self->{inc};

	\$CORE = undef;
	foreach (\@INC) {
		if ( -f \$_ . "/$path/Install/Files.pm") {
			\$CORE = \$_ . "/$path/Install/";
			last;
		}
	}

	sub deps { \@{ \$self->{deps} }; }

	sub Inline {
		my (\$class, \$lang) = \@_;
		+{ map { (uc(\$_) => \$self->{\$_}) } qw(inc libs typemaps) };
	}

1;
PM
}

sub installed_record {
    my ($prefix, $name, %given) = @_;
    require ExtUtils::Configure::Provider;
    (my $path = $name) =~ s{::}{/}g;
    write_file("$prefix/$path.pm", module($name, defined $given{version} ? $given{version} : '1.00'));
    write_file("$prefix/$path/Install/$_", "\n") for @{ $given{headers} || [] };
    ExtUtils::Configure::Provider::write_record("$prefix/$path/Install/Configure.txt",
        name => $name, version => '1.00', %given);
    return "$prefix/$path/Install";
}

sub as_new_makemaker {
    my ($code) = @_;
    require ExtUtils::MakeMaker;
    local $ExtUtils::MakeMaker::VERSION = '7.70';
    return $code->();
}

sub mymeta {
    my ($dir) = @_;
    return -f "$dir/MYMETA.json" ? read_file("$dir/MYMETA.json") : undef;
}

sub compiler_or_skip {
    require ExtUtils::Configure::Compiler;
    require Test::More;
    my $compiler = ExtUtils::Configure::Compiler->new;
    Test::More::plan(skip_all => q{no working C compiler}) unless $compiler->have_compiler;
    return $compiler;
}

sub probe {
    my ($probes, %given) = @_;
    require ExtUtils::Configure;
    require ExtUtils::Configure::Probe;
    my @said;
    my $got = ExtUtils::Configure::Probe::run(
        ref $probes eq q{ARRAY} ? $probes : [$probes],
        say => sub { push @said, join q{}, @_ },
        %given,
    );
    $got->{said} = join q{}, @said;
    return $got;
}

1;
