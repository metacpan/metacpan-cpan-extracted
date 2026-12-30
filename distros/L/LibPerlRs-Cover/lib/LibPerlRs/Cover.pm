package LibPerlRs::Cover;

# No module but strict and warnings is loaded here: everything loaded
# is paid for by every test process. (A test loads these two anyway.)
use strict;
use warnings;

our $VERSION = '0.02';

# Nothing done here may leave its errno behind: perl makes the exit
# status of a program that dies from it (255 when it is 0). So $! is
# put back after loading, after import and after INIT.
local $!;

require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

my $Started;
my @Pod;  # what followed "pod-" in "-coverage pod-also_private-xx"
my $Ignoring;  # -ignore / +ignore was given: LibPerlRs::Cover::Ignore is loaded

sub import {
    my $class = shift;
    return if $Started++;
    local $!;

    my $env = defined $ENV{LIBPERLRS_COVER_OPTIONS} ? $ENV{LIBPERLRS_COVER_OPTIONS}
            : defined $ENV{DEVEL_COVER_OPTIONS}     ? $ENV{DEVEL_COVER_OPTIONS}
            :                                         "";
    my @o = (@_, split /,/, $env);

    my ($db, $silent, $blib) = ("cover_db", 0, -d "blib" ? 1 : 0);
    my $default_inc = 1;
    my (@inc, @ignore, @unsupported);
    # branch and condition by default; "-coverage statement,subroutine"
    # leaves them out, and with them the hooks on the logical ops.
    my $decisions = 1;
    # Time by statement costs a clock reading per statement: only
    # when asked for ("-coverage time", or "all").
    my $timed = 0;
    # Pod coverage needs Pod::Coverage: only when asked for ("-coverage
    # pod", or "all" when Pod::Coverage is installed). 2: by name.
    my $pod = 0;
    while (@o) {
        local $_ = shift @o;
        /^-silent/ && do { $silent = shift @o; next };
        /^-db/     && do { $db     = shift @o; next };
        /^-blib/   && do { $blib   = shift @o; next };
        /^-merge/  && do { push @unsupported, "-merge 0" unless shift @o; next };
        /^-summary/ && do { shift @o; next };
        /^-coverage/ && do {
            my %c;
            while (@o && $o[0] !~ /^[-+]/) {
                my ($c, @opts) = split /-/, shift @o;
                next unless defined $c && length $c;
                $c{$c} = 1;
                @Pod = @opts if $c eq "pod";
                push @unsupported, "-coverage $c"
                    unless $c =~ /^(?:statement|subroutine|branch|condition|pod|time|all|default)$/;
            }
            $decisions = $c{branch} || $c{condition} || $c{all} || $c{default} ? 1 : 0;
            $timed     = $c{time} || $c{all} ? 1 : 0;
            $pod       = $c{pod} ? 2 : $c{all} ? 1 : 0;
            next;
        };
        /^([-+])inc/ && do {
            $default_inc = 0 if $1 eq "-";
            push @inc, shift @o while @o && $o[0] !~ /^[-+]/;
            next;
        };
        # -ignore drops Devel::Cover's own default, /Devel/Cover[./]. The
        # files of Devel::Cover and of this module are never reported
        # here, so both forms add to what is ignored.
        /^[-+]ignore/ && do {
            push @ignore, shift @o while @o && $o[0] !~ /^[-+]/;
            next;
        };
        push @unsupported, $_;
        shift @o while @o && $o[0] !~ /^[-+]/;
    }
    warn __PACKAGE__ . ": not supported yet, ignored: @unsupported\n"
        if @unsupported && !$silent;

    push @inc, grep !ref, @INC if $default_inc;
    if (@ignore) {
        require LibPerlRs::Cover::Ignore;
        LibPerlRs::Cover::Ignore::set(@ignore);
        $Ignoring = 1;
    }

    # The same choice Devel::Cover::DB::IO makes, without loading
    # anything: Sereal when both halves are installed, else JSON.
    my $has = sub {
        my $f = shift;
        for (@INC) { return 1 if !ref && -e "$_/$f" }
        0;
    };
    if ($pod && !$has->("Pod/Coverage.pm")) {
        warn __PACKAGE__ . ": Pod coverage is unavailable.  "
            . "Please install Pod::Coverage from CPAN.\n" if $pod > 1 && !$silent;
        $pod = 0;
    }

    my $format = $ENV{DEVEL_COVER_DB_FORMAT};
    unless ($format) {
        $format = $has->("Sereal/Decoder.pm") && $has->("Sereal/Encoder.pm")
            ? "Sereal" : "JSON";
    }

    # Like Devel::Cover: no block-scope optimisation (every statement
    # keeps its nextstate) and evals named "(eval N)[file:line]".
    $^P |= 0x004 | 0x100;

    my $err = _start($db, $format, join("\n", @inc), $blib ? 1 : 0, $Ignoring ? 1 : 0, $decisions, $timed, $pod, join("-", @Pod),
                     $0, $^O, sprintf("%vd", $^V));
    die __PACKAGE__ . ": $err\n" if length $err;
}

# This module is loaded first, so its INIT block runs first and its
# END block runs last.
INIT {
    local $!;
    if ($Started) {
        my $files = _snapshot();
        _judged(LibPerlRs::Cover::Ignore::judge($files)) if $Ignoring && length $files;
    }
}

END { _finish() if $Started }

# Write the database. The XS side does it alone unless it meets subs
# the database does not describe yet: their branches and conditions
# are worded by B::Deparse (see LibPerlRs::Cover::Deparse) and
# Pod::Coverage says whether they are documented (see
# LibPerlRs::Cover::Pod), both loaded for that only.
sub _finish {
    local ($@, $!, $?);
    my $r = _report("");
    for (1 .. 5) {
        last unless $r =~ s/^\?\n?//;
        _pause(1);
        print STDERR __PACKAGE__, ": describing ", scalar(() = $r =~ /^[ms]\t/mg), " subs for $0\n"
            if $ENV{LIBPERLRS_COVER_TIMING} && $r =~ /^[ms]\t/m;
        my $d = eval {
            my @d;
            push @d, LibPerlRs::Cover::Ignore::judge($r) if $Ignoring;
            if ($r =~ /^[ms]\t\d+\t\d+\td/m) {
                require LibPerlRs::Cover::Deparse;
                push @d, LibPerlRs::Cover::Deparse::describe($r);
            }
            if ($r =~ /^[ms]\t\d+\t\d+\td?p/m) {
                require LibPerlRs::Cover::Pod;
                push @d, LibPerlRs::Cover::Pod::describe($r, @Pod);
            }
            join "\n", @d;
        };
        my $err = $@;
        _pause(0);
        unless (defined $d) {
            $r = "can't describe the code: $err";
            last;
        }
        $r = _report($d);
    }
    $r = "can't settle the structure of the code" if $r =~ /^\?/;
    print STDERR __PACKAGE__ . ": $r\n" if length $r;
}

1;
__END__

=encoding utf-8

=head1 NAME

LibPerlRs::Cover - fast code coverage that writes a Devel::Cover database

=head1 SYNOPSIS

  # one program
  perl -MLibPerlRs::Cover script.pl

  # a test suite
  HARNESS_PERL_SWITCHES=-MLibPerlRs::Cover prove -l -r t

  # then report with Devel::Cover's own command
  cover

  # options follow "=", separated by commas, as with Devel::Cover
  perl -MLibPerlRs::Cover=-db,my_db,-coverage,statement,subroutine script.pl

=head1 DESCRIPTION

LibPerlRs::Cover collects statement, subroutine, branch and condition
coverage of a Perl program (and, when asked, pod and time) and writes
it in the database format of L<Devel::Cover> 1.52. It does not report:
run Devel::Cover's L<cover> on the database for text, HTML and the
other reports.

It is written in Rust on top of
L<libperl-rs|https://crates.io/crates/libperl-rs>. What it is for is
speed. Under Devel::Cover most of the time of a test suite goes to
work each process does once: loading Devel::Cover, and walking the
symbol table and the op trees through L<B>. Here that walk is native
code, and the parts that need Perl code (L<B::Deparse> for the text
of branches and conditions, L<Pod::Coverage> for pod) run only in a
process that meets a subroutine the database does not describe yet.
On the test suite of Plack, 154 test files, this took 23 to 28
seconds where Devel::Cover 1.52 took 92 and no coverage took 21.

The results are meant to be those of Devel::Cover 1.52. Where they
are not, see L</DIFFERENCES FROM Devel::Cover>.

=head1 OPTIONS

Options are given as with Devel::Cover: after C<=> on the command
line, separated by commas, or in an environment variable (see
L</ENVIRONMENT>).

=over 4

=item -db cover_db

The directory of the database. Default: F<cover_db> in the directory
the program starts in. Runs add to an existing database.

=item -coverage criterion ...

What to collect. The criteria are C<statement>, C<subroutine>,
C<branch>, C<condition>, C<pod>, C<time>, C<default> and C<all>.

Statement and subroutine coverage are always collected. The default
adds branch and condition. C<-coverage statement,subroutine> leaves
those two out, and the program then runs without the hooks on the
logical operators. C<time> and C<pod> are collected only when named,
or with C<all>.

C<pod> needs L<Pod::Coverage>. When it is named and Pod::Coverage is
not installed there is a warning; C<all> leaves pod out silently.
Options for Pod::Coverage follow C<pod>, joined with C<->, as with
Devel::Cover: C<-coverage pod-also_private-xx>.

=item -silent 1

Do not warn about options that are not supported.

=item -blib 1

Leave test files out of the report: files under F<t/>, files named
F<*.t>, and F<test.pl>. Default: on when the directory the program
starts in has a F<blib> directory.

=item -inc dir ... / +inc dir ...

Directories whose files are not reported on. The default is the
directories of C<@INC>. C<+inc> adds to them, C<-inc> replaces them.
A directory inside the one the program starts in is never left out:
it is taken for code under test.

=item -ignore regexp ... / +ignore regexp ...

Files whose names match one of the regular expressions are not
reported on. The name matched is the one in the database: relative
to the directory the program starts in for a file inside it, absolute
for any other. So C<+ignore ^t/lib/> leaves out the helper modules of
a test suite.

Both forms add to what is ignored. In Devel::Cover C<-ignore> also
drops its default pattern, the one for Devel::Cover's own files; here
those files, and the files of this module, are never reported on.

=item -merge 1, -summary 0

Accepted. Runs are always merged into the database, and there is no
summary to print.

=back

Other options of Devel::Cover (C<-select>, C<-dir>, C<-merge 0>, ...)
are not supported. They are ignored with a warning.

=head1 ENVIRONMENT

=over 4

=item LIBPERLRS_COVER_OPTIONS

=item DEVEL_COVER_OPTIONS

More options, separated by commas, added after those given to
C<import>. C<DEVEL_COVER_OPTIONS> is read only when
C<LIBPERLRS_COVER_OPTIONS> is not set.

=item DEVEL_COVER_DB_FORMAT

C<Sereal> or C<JSON>: the format of the database files. The default
is the one Devel::Cover chooses: Sereal when L<Sereal::Encoder> and
L<Sereal::Decoder> are installed, else JSON. Neither module is
loaded; the files are written by this module's own encoders.

=item LIBPERLRS_COVER_TIMING

When set, the time each phase took is printed to STDERR.

=back

=head1 DIFFERENCES FROM Devel::Cover

Compared with Devel::Cover 1.52, on perl 5.32 to 5.42.

Items 1 to 3 are what 1.52 does not report and this module does (the
development version of Devel::Cover reports them too). Items 4 and 5
are where what Devel::Cover itself does gets counted. Items 6 to 12
are limits of this module.

=over 4

=item 1.

Statements in a C<method> of the C<class> feature and in a C<my sub>.

=item 2.

Several anonymous subs on one line. 1.52 makes one entry of them,
with the count of one of them, a different one from run to run. Here
each has its entry.

=item 3.

Statements inside an operand of C<&&> or C<||>, as in
C<$x || do { ... }> and C<$c || grep { ... } @list>.

=item 4.

Subs called because Devel::Cover loads its modules or looks at a
value: an C<@INC> hook, an overloaded C<bool>. Here they are called
as often as without coverage.

=item 5.

Calls of an overloaded C<bool> (or of C<""> standing in for it) made
to learn the value of a condition. 1.52 asks for the truth of the
operands of C<&&> and the like itself, so the overload runs more
often, and for a class without C<bool> and with C<< fallback => 0 >>
the program dies. Here the overload runs as often as without
coverage. The price: when an object with overloading is the right
operand of C<&&>, C<||> or C<//> and the value is passed on without
being tested (C<my $x = $a || $obj>), it is counted as true, as in
the development version of Devel::Cover. When the next op tests the
value (C<if ($a || $obj)>) that result is used and the count is
exact.

=item 6.

A file loaded by a relative name after the program changed its
working directory is reported only when it is found from the
directory the program started in or the one it ends in.

=item 7.

A directory outside the project given with C<-I> is not reported on.
(1.52 leaves out only the C<@INC> perl was built with.)

=item 8.

B<A database written by Devel::Cover and one written by this module
cannot be mixed.> The two number the parts of a file differently. Use
a database with this module only.

=item 9.

One database is for runs that collect branch and condition coverage,
or for runs that do not; the same for pod, and for the options given
to pod. A run with other criteria stops with an error and writes
nothing. Delete the database to change criteria.

=item 10.

A branch or condition placed in another file by C<#line> is not
reported when no statement of its sub is in that file.

=item 11.

Pod coverage of a sub is kept in the database for as long as the
content of its file stays the same. When the pod is in another file
(C<pod_from>, or the parent classes that
L<Pod::Coverage::CountParents> counts), a change to that file alone
is not seen until the database is deleted.

=item 12.

Time is the time from one statement to the next, all of it. 1.52
leaves out the time spent in files that are not reported on.

=back

=head1 LIMITATIONS

=over 4

=item *

Needs perl 5.32 or later. Built and tested on Linux with perl 5.32 to
5.42 with threads and with perl 5.42 without threads. On each of 5.32
to 5.42 with threads the results were compared with those of
Devel::Cover 1.52, on the test scripts of Devel::Cover. Other
platforms are untested, as are programs that start threads.

=item *

The perl must have a shared libperl (C<perl -V:useshrplib> says
C<true>). With a static libperl the build fails at the link step, so
F<Makefile.PL> writes no Makefile for such a perl.

=item *

The top-level statements of a file loaded with C<require> are not
reported. Devel::Cover 1.52 does not report them either.

=item *

Building needs a Rust toolchain (C<cargo> 1.88 or later) and libclang. See the README of the
distribution.

=back

=head1 SEE ALSO

L<Devel::Cover>, whose database format, criteria and reports these
are, and L<cover>.

L<https://github.com/hkoba/perl-LibPerlRs-Cover> has the source, the
measurements against Devel::Cover and notes on how this module works.

L<https://github.com/hkoba/libperl-rs>

=head1 AUTHOR

Kobayasi, Hiroaki (hkoba)

=head1 LICENSE

Copyright (C) 2026 Kobayasi, Hiroaki.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

Parts of L<LibPerlRs::Cover::Deparse> and L<LibPerlRs::Cover::Pod>
follow code of Devel::Cover, copyright Paul Johnson, which is under
the same terms.

=cut
