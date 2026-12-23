package App::perlc::Git;

use strict;
use warnings;

use List::Util qw(sum);
use Moose;

use App::perlc::Path;
use App::perlc::Util qw(
    any
    lib_root_for_module
);

# Git repo, for finding lib dir to compile check when no .perlcrc saved
#
#     if ( App::perlc::Git->is_root($dir) ) {
#         my @lib_dirs = App::perlc::Git->new( root => $dir )->lib_dirs;
#     }

# Repo's top dir, holding the .git
has 'root' => (
    is       => 'ro',
    isa      => 'App::perlc::Path',
    required => 1,
);

# Dirs of modules not to compile check, such as t/lib
my %IS_EXCLUDED_DIR = map { $_ => 1 } qw(t xt inc blib local eg examples);

# True if $dir is a git repo's top dir.  .git is a file in a worktree or submodule
sub is_root {
    my ( $class, $dir ) = @_;

    return $dir->child('.git')->exists;
}

# Repo's lib dir: the one holding most of its modules, each placed by package.
# No majority: every lib dir found, most modules first, for the user to choose
sub lib_dirs {
    my $self = shift;

    my %modules_in;

    for my $file ( $self->pm_files ) {
        # Raw: only package lines needed, and those are ascii
        my $content = eval { $self->root->child($file)->slurp_raw } or next;
        my $lib_dir = lib_root_for_module( $file, $content )        or next;

        next if any { $IS_EXCLUDED_DIR{$_} } split m{/}, $lib_dir;

        $modules_in{$lib_dir}++;
    }

    my @lib_dirs = sort { $modules_in{$b} <=> $modules_in{$a} || $a cmp $b } keys %modules_in;

    my $total = sum( 0, values %modules_in );

    if ( @lib_dirs && $modules_in{ $lib_dirs[0] } * 2 > $total ) {
        @lib_dirs = $lib_dirs[0];
    }

    my @lib_dir_paths = map { $self->root->child($_) } @lib_dirs;

    return @lib_dir_paths;
}

# .pm files tracked in repo, relative to root; none if git can't list them
sub pm_files {
    my $self = shift;

    my $output = $self->_git_output(qw(ls-files -z -- *.pm)) or return;

    return split /\0/, $output;
}

# Branch checked out; none if HEAD detached or git can't tell
sub branch {
    my $self = shift;

    my $branch = $self->_git_output(qw(symbolic-ref --short -q HEAD)) or return;

    chomp $branch;

    return length $branch ? $branch : ();
}

# STDOUT of git @args, run in root; undef if it can't run or fails
sub _git_output {
    my ( $self, @args ) = @_;

    open my $fh, '-|', 'git', '-C', $self->root->stringify, @args
        or return;

    my $output = do { local $/ = undef; <$fh> };

    close $fh or return;

    return $output;
}

__PACKAGE__->meta->make_immutable;

1;

__END__
