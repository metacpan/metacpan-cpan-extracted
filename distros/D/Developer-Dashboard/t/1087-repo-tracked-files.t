use strict;
use warnings;

use Test::More;
use FindBin qw($Bin);
use File::Spec;

# ----------------------------------------------------------------
# Item 105. The repository tracks no build artefacts. Everything
# the build generates - the blib tree, the generated Makefile and
# MYMETA files, the XS bootstrap file, and the generated C and
# object files under xlib - is reproducible from source, and a
# tracked copy goes stale in place: the tracked generated bundle
# C was the proof 528 cause, when a clean checkout built the
# pre-item-98 engine because the tracked file gave make no reason
# to regenerate it. This pin reads the tracked file list itself
# (git ls-files) and asserts none of the artefact classes is on
# it. In a tree with no git metadata (a CPAN tarball) there is no
# tracked list to assert on and the file skips cleanly.
# ----------------------------------------------------------------

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

plan skip_all => 'tracked-file assertions need a git checkout'
  if !-d File::Spec->catdir( $REPO, '.git' );

my @tracked;
{
    open my $fh, '-|', 'git', '-C', $REPO, 'ls-files'
      or plan skip_all => 'git ls-files could not be run';
    @tracked = map { chomp; $_ } <$fh>;
    close $fh;
}
plan skip_all => 'git ls-files returned no files' if !@tracked;

my @CLASSES = (
    [ 'the blib tree'                => qr{^blib/} ],
    [ 'the generated Makefile'       => qr{^Makefile$} ],
    [ 'the generated MYMETA.json'    => qr{^MYMETA\.json$} ],
    [ 'the generated MYMETA.yml'     => qr{^MYMETA\.yml$} ],
    [ 'the XS bootstrap file'        => qr{(?:^|/)Dashboard\.bs$} ],
    [ 'the generated xlib C file'    => qr{^xlib/HtmlEscape\.c$} ],
    [ 'the compiled xlib object'     => qr{^xlib/HtmlEscape\.o$} ],
);

for my $class (@CLASSES) {
    my ( $name, $pattern ) = @$class;
    my @offenders = grep { $_ =~ $pattern } @tracked;
    is( scalar @offenders, 0, "no tracked file is $name" )
      or diag "$name: ", scalar @offenders, ' tracked, first of them: ',
      join( ', ', @offenders[ 0 .. ( $#offenders < 4 ? $#offenders : 4 ) ] );
}

done_testing();

__END__

=pod

=head1 NAME

t/1087-repo-tracked-files.t - the repository tracks no build artefacts

=head1 PURPOSE

Pins item 105: the tracked file list (git ls-files) carries none of
the build-artefact classes - nothing under blib, no generated
Makefile, MYMETA.json or MYMETA.yml, no Dashboard.bs, and no
generated C or object file for the xlib bundle.

=head1 WHY IT EXISTS

Tracked generated files go stale in place and the build then trusts
them: the tracked generated bundle C was the proof 528 cause, when a
clean checkout produced a library with no run_ps1 because the
tracked file gave make no reason to regenerate it. What the build
can regenerate, the repository must not carry.

=head1 WHEN TO USE

Run it when files are added to the repository, when the build's
generated outputs change, or when the ignore rules change.

=head1 HOW TO USE

Run with prove in the usual way, inside a git checkout. In a tree
without git metadata (a CPAN tarball) the file skips cleanly: there
is no tracked list there to assert on.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1087-repo-tracked-files.t

=head1 EXPECTED STATE

At the item 105 fix (the artefacts removed from tracking and the
ignore rules in place): all tests pass. At the master the item
opened on, every class is present - 262 files under blib alone -
and every assertion fails, naming its class and its count.

=cut
