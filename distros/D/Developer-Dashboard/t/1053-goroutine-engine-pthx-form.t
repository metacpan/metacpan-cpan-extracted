use strict;
use warnings;

use File::Spec;
use FindBin;
use Test::More;

# Item 81. xlib/GoRoutineEngine.h is compiled into the XS on
# every perl, threaded or not, and perl's headers give pTHX two
# different expansions: a real interpreter declaration where an
# interpreter context exists, and void where none does. A bare
# pTHX followed by a comma and a further parameter is therefore
# a declaration that only compiles in the first world - void
# may stand as a parameter only when it stands alone - and
# release 6.40 failed to build on a stock non-threaded perl for
# exactly that reason (a CPAN Testers report, grade UNKNOWN:
# the build stopped in xlib/HtmlEscape.o before any test ran).
#
# The portable idiom is the trailing-underscore pair: pTHX_
# prefixes the first real parameter and expands to the
# interpreter and a comma in the first world, to nothing in the
# second; aTHX_ is its call-site twin. Most of this header
# already speaks it. The pins:
#
#   1. eng_retire_clone and eng_go - the two functions that
#      pair the interpreter with a second, engine-specific
#      parameter - stand in the pTHX_ form.
#   2. A guard over the whole header: no bare pTHX stands next
#      to a comma anywhere in it. The legal bare forms cannot
#      trip the guard: pTHX_ never matches (the underscore
#      intervenes), and pTHX as a declaration's only parameter
#      (eng_handle_count and its siblings) carries no comma.
#      The census at the time of writing is six bare-pTHX
#      occurrences in the header, four of them the legal
#      sole-parameter form and two the offenders, and none in
#      comments, so the guard scans the header as it stands.
#
# Against master the two form assertions and the guard fail,
# on exactly the two offending declarations. After the header
# correction all three pass, and the controls below - the
# pTHX_ declarations present in number, the sole-parameter
# form still standing - pass in both worlds, so the guard is
# never passing vacuously.

my $header_path = File::Spec->catfile( $FindBin::Bin, '..', 'xlib', 'GoRoutineEngine.h' );
ok( -f $header_path, 'xlib/GoRoutineEngine.h is present in this tree' );

my $header = do {
    open my $fh, '<', $header_path or die "read $header_path: $!";
    local $/;
    <$fh>;
};
$header = '' if !defined $header;

like( $header, qr/eng_retire_clone\s*\(\s*pTHX_\s+PerlInterpreter/,
    'eng_retire_clone stands in the pTHX_ form, the underscore form prefixing its clone parameter' );
like( $header, qr/eng_go\s*\(\s*pTHX_\s+unsigned\s+long/,
    'eng_go stands in the pTHX_ form, the underscore form prefixing its handoff key' );

my @offenders;
while ( $header =~ /\bpTHX(?![A-Za-z0-9_])/g ) {
    my $pos  = $-[0];
    my $rest = substr( $header, $pos + 4 );
    my $prev = substr( $header, 0, $pos );
    my ($next_char) = $rest =~ /\A\s*(.)/s;
    my ($prev_char) = $prev =~ /(.)\s*\z/s;
    next if !( ( defined $next_char && $next_char eq ',' )
        || ( defined $prev_char && $prev_char eq ',' ) );
    my $line = 1 + ( substr( $header, 0, $pos ) =~ tr/\n// );
    push @offenders, "line $line";
}
is( scalar @offenders, 0,
    'no declaration in the header carries bare pTHX next to a comma' )
  or diag "bare pTHX next to a comma at: @offenders";

my $pthx_forms = () = $header =~ /\bpTHX_/g;
ok( $pthx_forms >= 10,
    "the header's pTHX_ declarations stand in number (found $pthx_forms), so the guard is not passing vacuously" );
like( $header, qr/eng_handle_count\(pTHX\)/,
    'the legal sole-parameter form (eng_handle_count) still stands and is not a guard offence' );

# Extension, from the first real non-threaded build (Peter's
# scratch perl: no ithreads, no multiplicity). The build caught
# the same disease in two further spellings the declarations
# above do not cover:
#
#   3. PERL_SET_CONTEXT(aTHX), at eng_retire_clone's restore
#      line: aTHX is the macro's argument, and where aTHX
#      expands to nothing the expansion receives no expression
#      at all - the build stopped there, before any test ran.
#      The cure is the header's own pool idiom: save the
#      caller's context in a variable and restore the variable.
#
#   4. On that perl PERL_SET_CONTEXT expands to a body that
#      references PL_thr_key, a symbol its libperl does not
#      define, so a context-switch call that compiles can
#      still kill the load. The calls in the threads-only
#      machinery (eng_worker_entry's, and both of
#      eng_retire_clone's) must sit under #ifdef USE_ITHREADS,
#      the guard their callers already live under; the calls
#      already under #ifdef MULTIPLICITY (the pool pair) and
#      the one already under USE_ITHREADS (eng_go's) are the
#      standing safe examples. This pin asserts the guard's
#      presence only - whether the built library loads on a
#      context-free perl is the build's proof, not this
#      file's, and this file does not claim it.

my $set_athx = () = $header =~ /PERL_SET_CONTEXT\s*\(\s*aTHX\s*\)/g;
is( $set_athx, 0,
    'no PERL_SET_CONTEXT call in the header passes bare aTHX as its argument' );

sub _guard_frames_at {
    my ($text) = @_;
    my @stack;
    for my $line ( split /\n/, $text ) {
        if ( $line =~ /^\s*#\s*ifdef\s+(MULTIPLICITY|USE_ITHREADS)\b/ ) {
            push @stack, lc($1) . '_true';
        }
        elsif ( $line =~ /^\s*#\s*ifndef\s+(MULTIPLICITY|USE_ITHREADS)\b/ ) {
            push @stack, lc($1) . '_false';
        }
        elsif ( $line =~ /^\s*#\s*(?:ifdef|ifndef|if)\b/ ) {
            push @stack, 'other';
        }
        elsif ( $line =~ /^\s*#\s*else\b/ ) {
            if (@stack) {
                $stack[-1] =~ s/_true\z/_false/ or $stack[-1] =~ s/_false\z/_true/;
            }
        }
        elsif ( $line =~ /^\s*#\s*endif\b/ ) {
            pop @stack;
        }
    }
    return \@stack;
}

my $set_calls = 0;
my @unguarded;
while ( $header =~ /PERL_SET_CONTEXT\s*\(/g ) {
    $set_calls++;
    my $pos    = $-[0];
    my $frames = _guard_frames_at( substr( $header, 0, $pos ) );
    next if grep { $_ eq 'multiplicity_true' || $_ eq 'use_ithreads_true' } @$frames;
    my $line = 1 + ( substr( $header, 0, $pos ) =~ tr/\n// );
    push @unguarded, "line $line";
}
is( $set_calls, 6,
    "the scan found the header's six PERL_SET_CONTEXT calls, so the guard pin is not passing vacuously" );
is( scalar @unguarded, 0,
    'every PERL_SET_CONTEXT call in the header sits under a multiplicity or ithreads guard' )
  or diag "unguarded PERL_SET_CONTEXT calls at: @unguarded";

done_testing;

__END__

=pod

=head1 NAME

t/1053-goroutine-engine-pthx-form.t - the GoRoutine engine header speaks the portable pTHX_ idiom

=head1 PURPOSE

Read xlib/GoRoutineEngine.h and pin the form of its
interpreter parameters: the two declarations that pair the
interpreter with a second parameter (eng_retire_clone,
eng_go) stand in the pTHX_ form, and no declaration in the
header carries bare pTHX next to a comma, with controls
proving the guard sees the header's legal forms and does not
pass vacuously.

=head1 WHY IT EXISTS

Item 81: release 6.40 failed to build on a stock non-threaded
perl, because pTHX expands to void there and a void parameter
among others is not C. Two declarations in the engine header
were written in the threaded-only spelling. The header's own
non-threaded design (eng_go already returns -1 where no
interpreter threads exist) shows the degradation was always
intended; these pins keep the form that lets it compile.

=head1 WHEN TO USE

Run it whenever the engine header changes, and as part of the
standard suite: it is the standing guard that a future
declaration cannot reintroduce the threaded-only spelling.

=head1 HOW TO USE

Run it with prove like any other test file. It reads the
header from the tree it sits in and needs no build, no XS and
no threaded perl, so it runs in every environment the suite
runs in - including the non-threaded one it exists for.

=head1 WHAT USES IT

The item 81 fix line: this file is the red at master and the
green the header correction must reach, and it stands in the
suite afterwards as the regression guard for the form.

=head1 EXAMPLES

At master the file fails three assertions, naming lines 1513
and 1538. After the two declarations are rewritten in the
pTHX_ form (and their call sites in aTHX_ form), the file
passes whole on threaded and non-threaded perls alike.

=cut
