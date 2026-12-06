package ExtUtils::Configure::Compiler;

use 5.008003;
use strict;
use warnings;

use Config ();
use File::Spec ();
use File::Temp ();

our $VERSION = '0.03';

our ($EMPTY, $CL_FAILURE);

BEGIN {
    $EMPTY      = "int main(void) { return 0; }\n";
    $CL_FAILURE = qr/\b(?:D9002|C4013)\b/;
}

sub new {
    my ($class, %given) = @_;
    my $self = bless {
        config => $given{config} || \%Config::Config,
        log    => $given{log},
        runner => $given{runner},
        count  => 0,
    }, $class;
    $self->{dir} = defined $given{dir}
        ? $given{dir}
        : File::Temp::tempdir('euc-XXXXXX', TMPDIR => 1, CLEANUP => 1);
    if (defined $self->{log} && $given{fresh}) {
        open my $fh, '>', $self->{log} or die "cannot write $self->{log}: $!";
        close $fh;
    }
    return $self;
}

sub config {
    my ($self, $key) = @_;
    my $value = $self->{config}{$key};
    return defined $value ? $value : '';
}

sub cc {
    my ($self) = @_;
    my $cc = $self->config('cc');
    return length $cc ? $cc : 'cc';
}

sub is_cl {
    my ($self) = @_;
    return $self->cc =~ /\bcl(?:\.exe)?\s*\z/i ? 1 : 0;
}

sub note {
    my ($self, @text) = @_;
    return unless defined $self->{log};
    open my $fh, '>>', $self->{log} or return;
    print {$fh} @text;
    close $fh;
    return;
}

sub path {
    my ($self, $name, $suffix) = @_;
    (my $safe = $name) =~ s/[^A-Za-z0-9_]/_/g;
    return File::Spec->catfile($self->{dir}, $safe . $suffix);
}

sub fresh_name {
    my ($self, $name) = @_;
    return $name . '_' . ++$self->{count};
}

sub write_source {
    my ($self, $name, $code) = @_;
    my $source = $self->path($name, '.c');
    open my $fh, '>', $source or die "cannot write $source: $!";
    print {$fh} $code;
    close $fh or die "cannot close $source: $!";
    $self->note("source $source:\n", $code, $code =~ /\n\z/ ? '' : "\n");
    return $source;
}

sub run {
    my ($self, $command) = @_;
    my ($status, $output) = $self->{runner}
        ? $self->{runner}->($command)
        : $self->_system($command);
    $output = '' unless defined $output;
    $self->note("command: $command\n", $output, $output =~ /\n\z/ || !length $output ? '' : "\n",
        "status: $status\n");
    return ($status, $output);
}

sub _system {
    my ($self, $command) = @_;
    my $catch = $self->path('output_' . ++$self->{count}, '.txt');
    my $null  = File::Spec->devnull;
    my $rc    = system(qq{$command > "$catch" 2>&1 < $null});
    my $status = $rc == 0 ? 0 : (($rc >> 8) || 1);
    my $output = '';
    if (open my $fh, '<', $catch) {
        local $/;
        $output = <$fh>;
        close $fh;
    }
    unlink $catch;
    return ($status, $output);
}

sub _joined {
    return join ' ', grep { defined && length } @_;
}

sub core_flag {
    my ($self) = @_;
    my $core = File::Spec->catdir($self->config('archlibexp'), 'CORE');
    return -f File::Spec->catfile($core, 'perl.h')
        ? qq{-I"$core"}
        : qq{-iwithsysroot "$core"};
}

sub perl_cflags {
    my ($self) = @_;
    return _joined($self->config('ccflags'), $self->config('optimize'), $self->core_flag);
}

sub perl_libs {
    my ($self) = @_;
    return _joined($self->config('ldflags'), $self->config('perllibs'));
}

sub _passed {
    my ($self, $status, $output, $made) = @_;
    return 0 unless $status == 0;
    return 0 if $self->is_cl && $output =~ $CL_FAILURE;
    return -e $made ? 1 : 0;
}

sub compile {
    my ($self, $name, $code, %given) = @_;
    my $source = $self->write_source($name, $code);
    my $object = $self->path($name, $self->config('_o') || '.o');
    my $flags  = _joined(
        $given{as} && $given{as} eq 'perl' ? $self->perl_cflags : '',
        $given{shared} ? $self->config('cccdlflags') : '',
        $given{cflags},
    );
    my $into = $self->is_cl ? qq{-Fo"$object"} : qq{-o "$object"};
    my ($status, $output) = $self->run(_joined($self->cc, $flags, '-c', qq{"$source"}, $into));
    my $ok = $self->_passed($status, $output, $object);
    unlink $source;
    unlink $object unless $ok && $given{keep};
    return { ok => $ok, object => $object, output => $output };
}

sub link {
    my ($self, $name, $code, %given) = @_;
    my $source  = $self->write_source($name, $code);
    my $program = $self->path($name, $self->config('_exe'));
    my $object  = $self->path($name, $self->config('_o') || '.o');
    my $perl    = $given{as} && $given{as} eq 'perl';
    my $flags   = _joined($perl ? $self->perl_cflags : '', $given{cflags});
    my $libs    = _joined($given{libs}, $perl ? $self->perl_libs : '');
    my $into    = $self->is_cl ? qq{-Fe"$program" -Fo"$object"} : qq{-o "$program"};
    my ($status, $output)
        = $self->run(_joined($self->cc, $flags, qq{"$source"}, $into, $libs));
    my $ok = $self->_passed($status, $output, $program);
    unlink $source, $object;
    unlink $program unless $ok && $given{keep};
    return { ok => $ok, program => $program, output => $output };
}

sub execute {
    my ($self, $program) = @_;
    my ($status, $output) = $self->run(qq{"$program"});
    return { ok => $status == 0 ? 1 : 0, status => $status, output => $output };
}

sub run_program {
    my ($self, $name, $code, %given) = @_;
    my $linked = $self->link($name, $code, %given, keep => 1);
    return $linked unless $linked->{ok};
    my $ran = $self->execute($linked->{program});
    unlink $linked->{program};
    return $ran;
}

sub shared {
    my ($self, $name, $code, %given) = @_;
    my $compiled = $self->compile($name, $code, %given, shared => 1, keep => 1);
    return $compiled unless $compiled->{ok};
    my $object = $compiled->{object};
    my $made   = $self->path($name, '.' . ($self->config('dlext') || 'so'));
    my $ld     = $self->config('ld') || $self->cc;
    my $into   = $self->is_cl ? qq{-out:"$made"} : qq{-o "$made"};
    my ($status, $output) = $self->run(
        _joined($ld, $self->config('lddlflags') || '-shared', $given{ldflags}, qq{"$object"}, $into));
    my $ok = $self->_passed($status, $output, $made) && -s $made ? 1 : 0;
    unlink $object, $made;
    return { ok => $ok, output => $output };
}

sub have_compiler {
    my ($self) = @_;
    return $self->link($self->fresh_name('compiler'), $EMPTY)->{ok};
}

1;

__END__

=head1 NAME

ExtUtils::Configure::Compiler - the compiler commands of ExtUtils::Configure

=head1 SYNOPSIS

    use ExtUtils::Configure::Compiler;

    my $compiler = ExtUtils::Configure::Compiler->new(log => 'configure.log');

    my $built = $compiler->link('hello', "int main(void) { return 0; }\n");
    print $built->{ok} ? "it links\n" : $built->{output};

=head1 DESCRIPTION

Builds a C source to an object, to a program or to a shared object with the
compiler perl was built with, and says whether it worked. The probes of
L<ExtUtils::Configure> are built on it.

Each step returns a hash with C<ok> and C<output>, which is all the compiler
wrote. Files are made in a temporary directory and removed.

=head1 METHODS

=head2 new

    my $compiler = ExtUtils::Configure::Compiler->new(%options);

C<log> is a file every command, source and output is added to, and C<fresh>
empties it first. C<config> is a hash to read in place of C<%Config>. C<dir>
is a directory to build in. C<runner> is a code reference called with a
command in place of running it, which returns a status and the output.

=head2 compile

    my $got = $compiler->compile($name, $source, cflags => '-DX', as => 'perl');

Source to object. C<as =E<gt> 'perl'> adds perl's own flags and its F<CORE>
directory. C<shared> adds the flags an object in a shared library needs.
C<keep> leaves the object in place, at C<< $got->{object} >>.

=head2 link

    my $got = $compiler->link($name, $source, cflags => '', libs => '-lm');

Source to program. C<keep> leaves the program in place, at
C<< $got->{program} >>.

=head2 run_program

    my $got = $compiler->run_program($name, $source, libs => '-lm');

Source to program, which is then run. C<ok> is an exit status of 0, and
C<status> and C<output> are the program's.

=head2 execute

    my $got = $compiler->execute($program);

Runs a program that C<link> kept.

=head2 shared

    my $got = $compiler->shared($name, $source, cflags => '-flto');

Source to object with the flags, then object to shared object with perl's
own link flags and C<ldflags>, and without C<cflags>.

=head2 have_compiler

True where an empty program links.

=head2 run

    my ($status, $output) = $compiler->run($command);

Runs a command, with what it wrote to either stream caught, and notes it in
the log.

=head2 cc

The compiler's command.

=head2 is_cl

True where the compiler is Microsoft's C<cl>.

=head2 config

    my $value = $compiler->config('lddlflags');

A value of perl's configuration, and an empty string where it has none.

=head2 core_flag

The flag that puts perl's F<CORE> directory on the include path.

=head2 perl_cflags

=head2 perl_libs

What C<as =E<gt> 'perl'> adds to a compile and to a link.

=head2 note

    $compiler->note("a line\n");

Adds text to the log.

=head2 path

=head2 fresh_name

=head2 write_source

Where a file of a given name and suffix is made, a name that has not been
used, and a source written to its file.


=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
