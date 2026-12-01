package App::BatchRelease::Source::Git 0.001;

# ABSTRACT: A local git checkout, as App::BatchRelease::State reads it

use 5.040;
use warnings FATAL => 'all';
use re '/aasx';
use Mojo::Base -base, -signatures;

use IPC::Run   ();
use Mojo::File ();


has root    => sub { die "App::BatchRelease::Source::Git needs a root\n" };
has id      => sub ($self) { $self->root };
has timeout => 60;
has tips    => sub { {} };

# The git program.  A test can point it elsewhere.
our @GIT = ('git');


sub git ( $self, @args ) {
    my ( $out, $err ) = ( q{}, q{} );
    my $root = $self->root;
    my $ok   = eval { IPC::Run::run( [ @GIT, '-C', $root, @args ], '<', \undef, '>', \$out, '2>', \$err, IPC::Run::timeout( $self->timeout ) ) };
    die "git @args in $root: $@" if !defined $ok && $@;
    my $status = $? >> 8;
    return ( $status, $out ) if wantarray;
    chomp $err;
    die "git @args in $root: exit $status: $err\n" if $status;
    return $out;
}


sub is_checkout ($self) {
    my ( $status, $top ) = $self->git(qw{rev-parse --show-toplevel});
    return 0 if $status;
    chomp $top;
    return Mojo::File->new($top)->realpath eq Mojo::File->new( $self->root )->realpath ? 1 : 0;
}


sub tip ( $self, $branch ) {
    return $self->tips->{$branch} // "refs/heads/$branch";
}


sub file ( $self, $path ) {
    my $tip = $self->tip( $self->default_branch );
    my ( $status, $content ) = $self->git( 'cat-file', '-p', "$tip:$path" );
    return if $status;
    return $content;
}


sub default_branch ($self) {
    return $self->{default_branch} //= do {
        my ( $status, $remote ) = $self->git(qw{symbolic-ref --quiet --short refs/remotes/origin/HEAD});
        chomp $remote;
        my $prefix = q{origin/};
        my $branch = !$status && index( $remote, $prefix ) == 0 ? substr( $remote, length $prefix ) : undef;
        for my $guess (qw{main master}) {
            last             if defined $branch;
            $branch = $guess if !( $self->git( qw{rev-parse --verify --quiet}, "refs/heads/$guess" ) )[0];
        }
        $branch // die "Cannot tell the default branch of ${\ $self->root }: origin/HEAD is not set, and there is no branch main or master\n";
    };
}


sub compare ( $self, $tag, $branch ) {
    return if ( $self->git( qw{rev-parse --verify --quiet}, "refs/tags/$tag^{commit}" ) )[0];
    my $log     = $self->git( qw{log --reverse --format=%H%x09%s}, "refs/tags/$tag.." . $self->tip($branch) );
    my @commits = map { my ( $sha, $subject ) = split m{\t}, $_, 2; { sha => $sha, subject => $subject // q{}, url => undef } } split m{\n}, $log;
    return { ahead_by => scalar @commits, commits => \@commits };
}


sub tags ($self) {
    return split m{\n}, $self->git(qw{for-each-ref --format=%(refname:short) refs/tags});
}


sub current_branch ($self) {
    my ( $status, $branch ) = $self->git(qw{symbolic-ref --quiet --short HEAD});
    return if $status;
    chomp $branch;
    return $branch;
}


sub changes ($self) {
    return split m{\n}, $self->git(qw{--no-optional-locks status --porcelain});
}


sub upstream ( $self, $branch ) {
    my $line = $self->git( 'for-each-ref', '--format=%(upstream)%09%(upstream:short)%09%(upstream:remotename)', "refs/heads/$branch" );
    chomp $line;
    my ( $ref, $name, $remote ) = split m{\t}, $line, 3;
    return if ( $ref // q{} ) eq q{};
    return { ref => $ref, name => $name, remote => $remote };
}


sub divergence ( $self, $branch, $ref ) {
    my $counts = $self->git( qw{rev-list --left-right --count}, "refs/heads/$branch...$ref" );
    chomp $counts;
    my ( $ahead, $behind ) = $counts =~ m{\A(\d+)\t(\d+)\z} or die "git rev-list in ${\ $self->root } gave no counts: $counts\n";
    return ( $ahead, $behind );
}


sub fetch ( $self, $remote ) {
    local $ENV{GIT_TERMINAL_PROMPT} = 0;
    $self->git( qw{fetch --quiet}, $remote );
    return;
}


sub switch ( $self, $branch ) {
    $self->git( qw{switch --quiet}, $branch );
    return;
}


sub pull ($self) {
    local $ENV{GIT_TERMINAL_PROMPT} = 0;
    $self->git(qw{pull --quiet --no-rebase --ff-only});
    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::BatchRelease::Source::Git - A local git checkout, as App::BatchRelease::State reads it

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use 5.040;
    use App::BatchRelease::Source::Git;

    my $source = App::BatchRelease::Source::Git->new( root => '/bogus/Foo-Bar' );
    my $branch = $source->default_branch;
    my $ahead  = $source->compare( '0.002', $branch );

=head1 DESCRIPTION

The source of L<App::BatchRelease::State/THE SOURCE> for a checkout on this
machine.  It runs the git program in the checkout, which must be git 2.23
or later, for C<git switch>.

Three methods write, and the rest only read: they change no file, ref or
configuration.  C<git status> runs with C<--no-optional-locks>, so it does
not even refresh the index.  The three that write are these:

=over

=item *

L</fetch> changes the refs of a remote and the tags, and no local branch or
work tree.

=item *

L</switch> and L</pull> change the branch that is checked out and the work
tree.  L<App::BatchRelease> calls them only with C<--pull-latest>, and never
on a dry run.

=back

None of them stashes, merges, rebases or resets.  The two that talk to a
remote run with C<GIT_TERMINAL_PROMPT=0>, so that git fails, rather than asks
for a password at the terminal.

Every command runs through L</git>, with a timeout, so a test can replace that
one method.

=head1 ATTRIBUTES

=head2 root

The directory of the checkout.  Required.

=head2 id

The name that the result of L<App::BatchRelease::State/release_state>
carries as C<repo>.  Default L</root>.

=head2 timeout

Seconds for each git command.  Default 60.

=head2 tips

A hash reference from the name of a branch to the ref that L</file> and
L</compare> read for that branch, in place of C<refs/heads/$branch>.  Default
empty.  A dry run with C<--pull-latest> points the default branch at its
upstream, so that the state is the one that the fast-forward would give.

=head1 METHODS

=head2 git

C<(@args)>.  Runs git with C<@args> in L</root>.  Standard input is empty.

Returns a string, the standard output.  In list context, it returns the exit
status and the standard output.

    my $head = $source->git(qw{rev-parse HEAD});
    my ( $status, $out ) = $source->git(qw{symbolic-ref --quiet HEAD});

In scalar context, it dies with the standard error when git exits with a
status other than 0.

=head2 is_checkout

Returns an integer: 1 when L</root> is the top of the work tree of a git
repository, and 0 for a directory inside one or no repository at all.

    die "not a checkout\n" if !$source->is_checkout;

=head2 tip

C<($branch)>.

Returns a string, the ref that stands for the branch C<$branch>: the one that
L</tips> gives, else C<refs/heads/$branch>.

    my $ref = $source->tip('main');    # refs/heads/main

=head2 file

C<($path)>.

Returns a string or undef: the content of the file at C<$path> on the default
branch, or undef when it is not there.

    my $ini = $source->file('dist.ini');

It reads the commit at the L</tip> of the
branch, not the work tree, as a forge would.

=head2 default_branch

Returns a string, the name of the default branch: the branch that
F<refs/remotes/origin/HEAD> points at, the one that C<git clone> sets.
Without it, C<main> or else C<master>, if a local branch has that name.
Memoized for the object.

    my $branch = $source->default_branch;

It dies when none of these is there.

=head2 compare

C<($tag, $branch)>.  As C<compare> in L<App::BatchRelease::State/THE SOURCE>.
The branch is read at its L</tip>.

Returns a HashRef or undef: undef when the tag does not exist, else
C<ahead_by> and every one of C<commits>, each with an undef C<url>.

    my $compared = $source->compare( '0.004', 'main' );

=head2 tags

Returns a list of strings, the name of every tag.

    my @tags = $source->tags;

=head2 current_branch

Returns a string or undef: the branch that is checked out, or undef when the
head is detached.

    my $branch = $source->current_branch // 'a detached head';

=head2 changes

Returns a list of strings, each path that C<git status> reports as changed or
untracked, as it reports it.  None for a clean work tree.

    my @changes = $source->changes;

=head2 upstream

C<($branch)>.

    my $upstream = $source->upstream('main');

Returns a HashRef or undef, the upstream of the local branch C<$branch>: a
hash reference of C<ref>, its full name, such as C<refs/remotes/origin/main>,
C<name>, its short name, such as C<origin/main>, and C<remote>, the remote
that L</fetch> fetches for it, which is C<.> for an upstream that is a local
branch.  Undef when the branch has no upstream.

=head2 divergence

C<($branch, $ref)>.

Returns a list of two integers: the commits of the local branch C<$branch>
that C<$ref> does not have, which is how far the branch is ahead of it, and
the commits of C<$ref> that the branch does not have, which is how far it is
behind.

    my ( $ahead, $behind ) = $source->divergence( 'main', 'refs/remotes/origin/main' );

It dies when git fails, or when C<git rev-list> gives no counts.

=head2 fetch

C<($remote)>.  Writes.  Fetches the remote C<$remote>, as C<git fetch> does.
It changes the refs of the remote and the tags, and no local branch or work
tree.

Returns nothing.

    $source->fetch('origin');

It dies with the standard error of git when git fails.

=head2 switch

C<($branch)>.  Writes.  Checks out the local branch C<$branch>.

Returns nothing.

    $source->switch('main');

Git refuses
when that would overwrite a change in the work tree, and then this dies with
its standard error.

=head2 pull

Writes.  Brings the branch that is checked out up to its upstream with
C<git pull --ff-only>: a fast-forward, or nothing.  It passes C<--no-rebase>
too, so that a C<pull.rebase> in the configuration cannot make it rebase.

Returns nothing.

    $source->pull;

It dies with the standard error of git when git fails, as when the branch cannot
fast-forward.

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<App::BatchRelease|App::BatchRelease>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/App-BatchRelease/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC


Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
