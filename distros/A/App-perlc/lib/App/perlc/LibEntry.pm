package App::perlc::LibEntry;

use strict;
use warnings;

use Carp qw(confess);
use List::Util qw(any);
use Moose;

use App::perlc::Util qw(perl_pkg_to_file);

use namespace::autoclean;

# Entry in lib dir: lib dir itself (root namespace ''), namespace (Foo::,
# a dir) or package (Foo, a .pm).  Foo.pm and Foo/ are two entries.
#
#     my $lib = App::perlc::LibEntry->new( lib_dir => path('lib') );
#     my @names = map { $_->name } $lib->children;    # ('App')

has 'lib_dir' => (
    is       => 'ro',
    isa      => 'Path::Tiny',
    required => 1,
);

# Foo::Bar for package, Foo::Bar:: for namespace, '' for lib dir
has 'pkg' => (
    is      => 'ro',
    isa     => 'Str',
    default => '',
);

sub BUILD {
    my $self = shift;

    my $pkg = $self->pkg;

    if ( !$self->is_lib_dir && $pkg !~ /\A\w+(?:::\w+)*(?:::)?\z/x ) {
        confess "pkg '$pkg' is not a package or namespace";
    }

    return;
}

# The lib dir itself, root namespace ''
sub is_lib_dir {
    my $self = shift;

    return $self->pkg eq '';
}

sub is_namespace {
    my $self = shift;

    return $self->is_lib_dir || $self->pkg =~ /::\z/;
}

sub is_package {
    my $self = shift;

    return !$self->is_namespace;
}

# pkg without trailing ::, so Foo.pm and Foo/ share name Foo
sub name {
    my $self = shift;

    ( my $name = $self->pkg ) =~ s/::\z//;

    return $name;
}

# Relative to lib dir: Foo/Bar.pm, Foo/Bar, or '.' for lib dir
sub file {
    my $self = shift;

    return $self->is_lib_dir ? '.' : perl_pkg_to_file( $self->pkg );
}

sub path {
    my $self = shift;

    return $self->lib_dir->child( $self->file );
}

sub exists {    ## no critic (ProhibitBuiltinHomonyms) a method, so never confused with the builtin
    my $self = shift;

    return $self->is_namespace ? $self->path->is_dir : $self->path->is_file;
}

# Entries directly in namespace: files and dirs named as packages.
# Symlinks followed, as perl does; loop back to a dir above skipped.
# Sorted by name, package before namespace of same name.
sub children {
    my ( $self, %args ) = @_;

    my $is_or_contains_package = delete $args{is_or_contains_package};
    my $unique_name            = delete $args{unique_name};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    confess "children of package '@{[ $self->pkg ]}'" if $self->is_package;

    # Real paths of this namespace's dir and each above it, to lib dir.
    # Symlinked dir leading back to one is a loop: not followed.
    my %is_open_dir = do {
        my @names = split /::/, $self->name;

        map { $self->lib_dir->child( @names[ 0 .. $_ - 1 ] )->realpath => 1 } 0 .. @names;
    };

    my @children;

    for my $path ( $self->path->children ) {
        my $basename
            = $path->is_file && $path->basename =~ /\A(\w+)\.pm\z/x ? $1
            : $path->is_dir  && $path->basename =~ /\A(\w+)\z/x     ? "$1::"
            :                                                         undef;

        next if !$basename;

        next if $path->is_dir && $is_open_dir{ $path->realpath };

        my $child = __PACKAGE__->new(
            lib_dir => $self->lib_dir,
            pkg     => $self->pkg . $basename,
        );

        push @children, $child;
    }

    my @sorted = sort { $a->name cmp $b->name || $a->is_namespace <=> $b->is_namespace } @children;

    if ($is_or_contains_package) {
        @sorted = grep { $_->is_package || $_->contains_package } @sorted;
    }

    # Sorted above: package before namespace, so package kept
    if ($unique_name) {
        my %seen_name;

        @sorted = grep { !$seen_name{ $_->name }++ } @sorted;
    }

    return @sorted;
}

# True if package anywhere beneath namespace
sub contains_package {
    my $self = shift;

    confess "contains_package of package '@{[ $self->pkg ]}'" if $self->is_package;

    my @entries = $self->children;

    # Namespace's children to the back, so breadth first: package near top
    # ends search early
    while ( my $entry = shift @entries ) {
        return 1 if $entry->is_package;

        push @entries, $entry->children;
    }

    return 0;
}

# Every package beneath namespace, at any depth, in walk order.  Symlinks
# followed, except loops.
sub all_packages {
    my $self = shift;

    confess "all_packages of package '@{[ $self->pkg ]}'" if $self->is_package;

    my @all_packages;
    my @entries = $self->children;

    # Namespace's children in its place, so walk is depth first
    while ( my $entry = shift @entries ) {
        if ( $entry->is_package ) {
            push @all_packages, $entry;
        } else {
            unshift @entries, $entry->children;
        }
    }

    return @all_packages;
}

# Namespaces of packages beneath namespace, sorted.  Each top level one
# followed down while no package of its own and single child, and into any
# namespace holding one of as_finely_as: App::perlc beside App::Ack, not App.
#
#     $lib->namespaces;                                      # ('App::perlc')
#     $site->namespaces( as_finely_as => ['App::perlc'] );    # ('App::Ack', 'App::perlc')
sub namespaces {
    my ( $self, %args ) = @_;

    my $as_finely_as = delete $args{as_finely_as} // [];

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my %is_given_namespace = map { $_ => 1 } @$as_finely_as;

    # Every namespace above one given: App for App::perlc, and A::B, A for A::B::C
    my %holds_given_namespace;

    for my $given_namespace (@$as_finely_as) {
        my $holder = $given_namespace;

        while ( $holder =~ s/::\w+\z// ) {
            $holds_given_namespace{$holder} = 1;
        }
    }

    my @namespaces;
    my @entries = $self->children( is_or_contains_package => 1, unique_name => 1 );

    while ( my $entry = shift @entries ) {
        my $name = $entry->name;

        if ( $is_given_namespace{$name} ) {
            push @namespaces, $name;
            next;
        }

        # Holds a namespace given: its children in its place, keeping order
        if ( $entry->is_namespace && $holds_given_namespace{$name} ) {
            unshift @entries, $entry->children( is_or_contains_package => 1, unique_name => 1 );
            next;
        }

        # Down single child chains without package
        while ( $entry->is_namespace ) {
            my @children = $entry->children( is_or_contains_package => 1, unique_name => 1 );

            last if @children != 1;

            ($entry) = @children;
        }

        push @namespaces, $entry->name;
    }

    return @namespaces;
}

# Lib dirs of among (Path::Tiny) sharing one of namespaces with this one, in
# among's order
#
#     $lib->lib_dirs_sharing_namespaces( among => [ map { path($_) } @INC ] );
sub lib_dirs_sharing_namespaces {
    my ( $self, %args ) = @_;

    my $among = delete $args{among} // confess 'among is required';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my %is_own_namespace = map { $_ => 1 } $self->namespaces;

    my @lib_dirs_sharing_namespaces = grep {
        any { $is_own_namespace{$_} }
            __PACKAGE__->new( lib_dir => $_ )->namespaces
    } @$among;

    return @lib_dirs_sharing_namespaces;
}

__PACKAGE__->meta->make_immutable;

1;

__END__
