package App::perlc::Path;

use strict;
use warnings;

BEGIN {
    our @EXPORT_OK = qw(
        path
    );
}

use Carp qw(confess);
use Config qw(%Config);
use Cwd ();
use Exporter qw(import);
use File::Basename ();
use File::Copy     ();
use File::Glob     ();
use File::Path     ();
use File::Spec     ();
use File::Temp     ();

use App::perlc::Util qw(any);

# Path of a file or dir: the part of Path::Tiny that perlc and its tests use,
# by the same names, over core modules.  Build side only.  Never changes; its
# string always has "/" separators, even on Windows, and no trailing "/".
#
#     my $perlcrc = path('lib')->child('.perlcrc');    # lib/.perlcrc
#     print "$perlcrc\n" if $perlcrc->exists;

use overload (
    q{""}    => sub { $_[0]->stringify },
    bool     => sub {1},
    fallback => 1,
);

# ------------------------------------------------------------------------------
# Functions and class methods

# Path of parts joined, or of a path as it is.  A leading ~ or ~user is that
# user's home dir, as in --lib=~/repo/lib, which the shell leaves alone.
sub path {
    my ( $first, @rest ) = @_;

    return $first if ref $first eq __PACKAGE__ && !@rest;

    if ( defined $first && $first =~ m{\A(~[\w.-]*)(?=/|\z)} ) {
        my $tilde = $1;
        my ($home_dir) = File::Glob::bsd_glob($tilde);

        # An unknown user's is left as it is
        if ( defined $home_dir ) {
            $first =~ s/\A\Q$tilde\E/$home_dir/;
        }
    }

    return __PACKAGE__->_new( $first, @rest );
}

sub cwd {
    my $class = shift;

    return $class->_new( Cwd::getcwd() );
}

# This user's home dir, as the environment gives it; undef if unset or missing
sub home_dir {
    my $class = shift;

    my $home = $ENV{ $Config{osname} eq 'MSWin32' ? 'USERPROFILE' : 'HOME' };

    my $home_dir = defined $home && -d $home ? $class->_new($home) : undef;

    return $home_dir;
}

# As path, but ~ is an ordinary character
sub _new {
    my ( $class, @parts ) = @_;

    confess 'every part of a path must have a length' if !@parts || any { !defined || !length } @parts;

    # Root dir: / and Foo join as /Foo, not //Foo, a network path on Windows
    if ( @parts > 1 ) {
        $parts[0] =~ s{/\z}{};
    }

    my $path = File::Spec->canonpath( join '/', @parts );

    if ( $Config{osname} eq 'MSWin32' ) {
        $path =~ tr{\\}{/};
    }

    # A file named ~, not a home dir if its string is given to path
    if ( $path =~ /\A~/ ) {
        $path = "./$path";
    }

    my $self = bless { path => $path }, $class;

    return $self;
}

# ------------------------------------------------------------------------------
# The path itself, whether or not it exists

sub stringify {
    my $self = shift;

    return $self->{path};
}

# '' for the root dir, as it has no name
sub basename {
    my $self = shift;

    my $basename = $self->is_rootdir ? '' : File::Basename::basename( $self->{path} );

    return $basename;
}

# The dir holding it, or the one $levels up.  That of .. is ../.., not the
# dir named before it, which .. already leaves.
sub parent {
    my ( $self, $levels ) = @_;

    my $parent = $self->{path};

    for ( 1 .. $levels || 1 ) {
        $parent
            = $parent eq '.'               ? '..'
            : $parent =~ m{(?:\A|/)\.\.\z} ? "$parent/.."
            :                                File::Basename::dirname($parent);
    }

    return ref($self)->_new($parent);
}

sub child {
    my ( $self, @parts ) = @_;

    return ref($self)->_new( $self->{path}, @parts );
}

sub sibling {
    my ( $self, @parts ) = @_;

    return $self->parent->child(@parts);
}

sub is_rootdir {
    my $self = shift;

    return $self->{path} eq $self->parent->stringify;
}

sub absolute {
    my $self = shift;

    return ref($self)->_new( File::Spec->rel2abs( $self->{path} ) );
}

# Relative to $base, by default the cwd
sub relative {
    my ( $self, $base ) = @_;

    my @base = defined $base ? "$base" : ();

    return ref($self)->_new( File::Spec->abs2rel( $self->{path}, @base ) );
}

# Absolute, with symlinks followed.  Part by part, each link's target found from
# its resolved dir, as Cwd doesn't follow a link to a dir on Windows (#470)
sub realpath {
    my $self = shift;

    my $max_links  = 100;    # More is a loop
    my $link_count = 0;

    my $absolute = $self->absolute;
    my ( $resolved, @parts ) = $absolute->_root_and_parts;

    while (@parts) {
        my $next = $resolved->child( shift @parts );

        if ( -l $next->{path} ) {
            if ( ++$link_count > $max_links ) {
                die "Could not find the real path of $self: its symlinks loop\n";
            }

            my $target = ref($self)->_new( File::Spec->rel2abs( readlink( $next->{path} ), $resolved->{path} ) );

            ( $resolved, my @target_parts ) = $target->_root_and_parts;
            unshift @parts, @target_parts;
        } else {
            $resolved = $next;
        }
    }

    # Any .. left, and whether it exists
    my $realpath = Cwd::realpath( $resolved->{path} );
    die "Could not find the real path of $self: $!\n" if !defined $realpath;

    return ref($self)->_new($realpath);
}

# True if both lead to the same file or dir, which must exist
sub is_same_as {
    my ( $self, $other ) = @_;

    my @realpaths = map { $_->realpath->stringify } $self, $other;

    # Each may be in the case the user typed
    if ( $Config{osname} eq 'MSWin32' ) {
        @realpaths = map {lc} @realpaths;
    }

    return $realpaths[0] eq $realpaths[1];
}

# Of an absolute path: its root dir, with any Windows drive, and each name below it
sub _root_and_parts {
    my $self = shift;

    my ( $volume, $dirs ) = File::Spec->splitpath( $self->{path}, 1 );

    my $root  = ref($self)->_new("$volume/");
    my @parts = grep {length} split m{/}, $dirs;

    return ( $root, @parts );
}

# ------------------------------------------------------------------------------
# What is there.  Reading it dies if it can't, naming the path and why.

sub exists {    ## no critic (ProhibitBuiltinHomonyms) a method, so never confused with the builtin
    my $self = shift;

    return -e $self->{path};
}

sub is_dir {
    my $self = shift;

    return -d $self->{path};
}

# Anything but a dir
sub is_file {
    my $self = shift;

    return -e $self->{path} && !-d _;
}

# Uid of its owner, always 0 on Windows.  -1, no user's, if it can't be read, or is a
# symlink to what another user owns.
sub owner {
    my $self = shift;

    my ($link_owner)   = ( lstat $self->{path} )[4];
    my ($target_owner) = ( stat $self->{path} )[4];

    my $owner = defined $target_owner && $target_owner == $link_owner ? $target_owner : -1;

    return $owner;
}

# Everything in the dir, in no order, or only the names matching $name_regex
sub children {
    my ( $self, $name_regex ) = @_;

    opendir my $dh, $self->{path}
        or die "Could not read $self: $!\n";
    my @names = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
    closedir $dh;

    if ( defined $name_regex ) {
        @names = grep {/$name_regex/} @names;
    }

    my @children = map { $self->child($_) } @names;

    return @children;
}

sub slurp_raw {
    my $self = shift;

    return $self->_slurp(':raw');
}

sub slurp_utf8 {
    my $self = shift;

    return $self->_slurp(':raw:encoding(UTF-8)');
}

sub _slurp {
    my ( $self, $layers ) = @_;

    open my $fh, "<$layers", $self->{path}
        or die "Could not read $self: $!\n";
    my $content = do { local $/ = undef; <$fh> };
    close $fh
        or die "Could not read $self: $!\n";

    return $content;
}

# chomp => 1: without line endings, Windows ones too
sub lines_raw {
    my ( $self, $options ) = @_;

    return _lines( $self->slurp_raw, $options );
}

sub lines_utf8 {
    my ( $self, $options ) = @_;

    return _lines( $self->slurp_utf8, $options );
}

sub _lines {
    my ( $content, $options ) = @_;

    my @lines = split /(?<=\n)/, $content;

    if ( $options->{chomp} ) {
        s/\r?\n\z// for @lines;
    }

    return @lines;
}

# ------------------------------------------------------------------------------
# Changes to what is there.  Those that write or make it return the path, to
# chain.

# For the platform's line endings
sub spew {
    my ( $self, $content ) = @_;

    return $self->_spew( '', $content );
}

sub spew_raw {
    my ( $self, $content ) = @_;

    return $self->_spew( ':raw', $content );
}

sub spew_utf8 {
    my ( $self, $content ) = @_;

    return $self->_spew( ':raw:encoding(UTF-8)', $content );
}

sub _spew {
    my ( $self, $layers, $content ) = @_;

    my $fh = $self->_open_to_write(">$layers");

    print {$fh} $content
        or die "Could not write $self: $!\n";
    close $fh
        or die "Could not write $self: $!\n";

    return $self;
}

# Handle to write it with
sub openw {
    my $self = shift;

    return $self->_open_to_write('>');
}

sub _open_to_write {
    my ( $self, $mode ) = @_;

    open my $fh, $mode, $self->{path}
        or die "Could not write $self: $!\n";

    return $fh;
}

# The file, empty if new, and any missing dirs above it
sub touchpath {
    my $self = shift;

    $self->parent->mkdir;

    close $self->_open_to_write('>>')
        or die "Could not write $self: $!\n";

    return $self;
}

# With any missing dirs above it; fine if it exists
sub mkdir {    ## no critic (ProhibitBuiltinHomonyms) a method, so never confused with the builtin
    my $self = shift;

    File::Path::make_path( $self->{path} );

    return $self;
}

sub chmod {    ## no critic (ProhibitBuiltinHomonyms) a method, so never confused with the builtin
    my ( $self, $mode ) = @_;

    CORE::chmod $mode, $self->{path}
        or die "Could not chmod $self: $!\n";

    return $self;
}

# Copy a file to $to, a file
sub copy {
    my ( $self, $to ) = @_;

    File::Copy::copy( $self->{path}, "$to" )
        or die "Could not copy $self to $to: $!\n";

    return path($to);
}

# Rename to $to, within a filesystem
sub move {
    my ( $self, $to ) = @_;

    rename $self->{path}, "$to"
        or die "Could not move $self to $to: $!\n";

    return path($to);
}

# A file; fine if it is gone already
sub remove {
    my $self = shift;

    unlink $self->{path}
        or $!{ENOENT}
        or die "Could not remove $self: $!\n";

    return;
}

# A dir and everything in it
sub remove_tree {
    my $self = shift;

    File::Path::remove_tree( $self->{path} );

    return;
}

# New empty file in the dir, or as a class method in the system's temp dir, with
# File::Temp's options.  Removed with the returned path unless UNLINK => 0.
sub tempfile {
    my ( $invocant, %options ) = @_;

    my $dir  = ref $invocant ? $invocant->stringify : File::Spec->tmpdir;
    my $temp = File::Temp->new( DIR => $dir, %options );
    close $temp
        or die "Could not write $temp: $!\n";

    my $tempfile = __PACKAGE__->_new( $temp->filename )->absolute;
    $tempfile->{temp} = $temp;    # Its file is removed with it

    return $tempfile;
}

1;
