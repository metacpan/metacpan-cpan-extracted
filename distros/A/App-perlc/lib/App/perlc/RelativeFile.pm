package App::perlc::RelativeFile;

use strict;
use warnings;

use File::Basename ();
use File::Spec     ();

use App::perlc::LibPath;
use App::perlc::Util qw(
    lazy_confess
    perl_file_to_pkg
    perl_pkg_to_file
    throw_usage_error
);

# Existing file, dir, package or namespace in lib dir, from just one of:
#   value: as given to option, path or package guessed; bad one throws
#          App::perlc::UsageError
#   file:  relative to lib dir (Foo/Bar.pm, or Foo/Bar for dir); bad one confesses
#   pkg:   Foo::Bar, or Foo::Bar:: for namespace; bad one confesses
# In a value, dirs keep a trailing "/", namespaces "::", so Foo/Bar/ is Foo::Bar::
#
# Other args:
#   option:       command line option, for error messages; required with value
#   is_namespace: with value, reads a package as a namespace
#
# Validated now, not on first use.
sub new {
    my ( $class, %args ) = @_;

    my $option       = delete $args{option};
    my $value        = delete $args{value};
    my $file         = delete $args{file};
    my $pkg          = delete $args{pkg};
    my $is_namespace = delete $args{is_namespace};

    lazy_confess("Unrecognized parameters: @{[ keys %args ]}") if keys %args;

    my $given_count = grep {defined} $value, $file, $pkg;

    lazy_confess('one and only one value, file or pkg is required') if $given_count != 1;

    # A "/" or ".pm" ending makes a path, else a package
    my $is_path_value = defined $value && $value =~ m{/|\.pm\z};

    if ( defined $value ) {
        lazy_confess('option is required with value') if !defined $option;

        if ($is_path_value) {
            my @path_parts   = File::Spec->splitdir( File::Spec->canonpath($value) );
            my $up_dir_count = grep { $_ eq File::Spec->updir } @path_parts;

            if ( File::Spec->file_name_is_absolute($value) || $up_dir_count ) {
                throw_usage_error("$option path must be relative to the lib directory: $value");
            }

            # Any other path already a dir
            if ( $is_namespace && $value =~ /\.pm\z/ ) {
                throw_usage_error("$option $value must be a namespace or directory, not a file");
            }

            $pkg = perl_file_to_pkg( join '/', @path_parts );
        } else {
            $pkg = $value;

            if ($is_namespace) {
                $pkg =~ s/[:]*\z/::/;
            }
        }
    }

    $pkg ||= perl_file_to_pkg($file);

    my $relative_file = bless {
        option       => $option,
        value        => $value,
        pkg          => $pkg,
        file         => perl_pkg_to_file($pkg),     # Even if given, as ./Foo.pm is Foo.pm
        is_namespace => scalar( $pkg =~ /::\z/ ),
    }, $class;

    if ( !$relative_file->exists ) {
        my $lib_path = App::perlc::LibPath::lib_path();

        if ( defined $value ) {
            my $no_match_message = "$option $value does not match anything in @{[ App::perlc::LibPath::given_lib_path() ]}";

            # Package given, but only its namespace's dir exists: how to name that
            ( my $namespace_dir = $relative_file->file ) =~ s/\.pm\z//;

            if ( !$is_path_value && !$relative_file->is_namespace && -d "$lib_path/$namespace_dir" ) {
                $no_match_message .= "\nFor the namespace, use @{[ $relative_file->pkg ]}:: or $namespace_dir/";
            }

            throw_usage_error($no_match_message);
        }

        lazy_confess("pkg @{[ $relative_file->pkg ]} (file @{[ $relative_file->file ]}) does not match anything in $lib_path");
    }

    return $relative_file;
}

sub option {
    my $self = shift;

    return $self->{option};
}

# As given on the command line
sub value {
    my $self = shift;

    return $self->{value};
}

sub has_value {
    my $self = shift;

    return defined $self->{value};
}

# Foo::Bar, or Foo::Bar:: for a namespace
sub pkg {
    my $self = shift;

    return $self->{pkg};
}

# Foo/Bar.pm, or Foo/Bar for a namespace; always from pkg
sub file {
    my $self = shift;

    return $self->{file};
}

sub is_namespace {
    my $self = shift;

    return $self->{is_namespace};
}

sub is_valid_pkg {
    my $self = shift;

    return $self->pkg =~ /\A\w+(?:::\w+)*(?:::)?\z/x;
}

# Last component of file: Bar.pm for a package, Bar for a namespace
sub basename {
    my $self = shift;

    my $basename = File::Basename::basename( $self->file );

    return $basename;
}

# All but last component of file: Foo for Foo/Bar.pm and Foo/Bar, . for Foo.pm
sub dirname {
    my $self = shift;

    my $dirname = File::Basename::dirname( $self->file );

    return $dirname;
}

# App::perlc::RelativeFile of each namespace holding it, outermost first: Foo::
# and Foo::Bar:: for Foo::Bar::Baz and for Foo::Bar::Baz::
sub namespaces {
    my $self = shift;

    my @names = split /::/, $self->pkg;

    my @namespaces = map { __PACKAGE__->new( pkg => join( '::', @names[ 0 .. $_ ] ) . '::' ) } 0 .. $#names - 1;

    return @namespaces;
}

# True for itself, or anything beneath this namespace: Foo:: subsumes Foo::Bar,
# not Foo
sub subsumes {
    my ( $self, $relative_file ) = @_;

    my $pkg = $self->pkg;

    my $subsumes
        = $self->is_namespace
        ? index( $relative_file->pkg, $pkg ) == 0
        : $relative_file->pkg eq $pkg;

    return $subsumes;
}

# Absolute: lib dir path, then file
sub full_path {
    my $self = shift;

    my $full_path = App::perlc::LibPath::lib_path() . '/' . $self->file;

    return $full_path;
}

sub exists {    ## no critic (ProhibitBuiltinHomonyms) a method, so never confused with the builtin
    my $self = shift;

    return 0 if !$self->is_valid_pkg;

    my $exists = $self->is_namespace ? -d $self->full_path : -f $self->full_path;

    return $exists;
}

1;

__END__

=head1 NAME

App::perlc::RelativeFile - A package or namespace in the lib directory, as perlc plugins see it

=head1 SYNOPSIS

    sub on_build_filter {
        my ( $self, $relative_file ) = @_;

        # Leave out everything beneath a namespace named Test, such as Foo::Test::Bar
        my $is_in_test_namespace = grep { $_->basename eq 'Test' } $relative_file->namespaces;

        return !$is_in_test_namespace;
    }

=head1 DESCRIPTION

perlc gives plugin hooks each package or namespace in the lib directory as an App::perlc::RelativeFile.

A package is a ".pm" file, such as Foo::Bar for Foo/Bar.pm.  A namespace is a directory, written with a trailing "::", such as Foo::Bar:: for Foo/Bar; it holds the packages beneath it, however deep.  A package and a namespace can share a name, as Foo::Bar and Foo::Bar:: do.

=head1 METHODS

Plugins can rely on these methods, and only these.

=over 4

=item pkg

Returns the package name, such as Foo::Bar, or Foo::Bar:: for a namespace.

=item file

Returns the path relative to the lib directory, with "/" separators: Foo/Bar.pm for a package, or Foo/Bar for a namespace.

=item is_namespace

Returns true for a namespace, false for a package.

=item basename

Returns the last component of file: Bar.pm for a package, or Bar for a namespace.

=item dirname

Returns all but the last component of file: Foo for Foo/Bar.pm and for Foo/Bar, or "." for Foo.pm.

=item full_path

Returns the absolute path of the package's file, or of the namespace's directory: the lib directory's path, then file.

=item namespaces

Returns an App::perlc::RelativeFile for each namespace holding it, outermost first: Foo:: and Foo::Bar:: for Foo::Bar::Baz, and for Foo::Bar::Baz:: too.

=item subsumes( $relative_file )

For a namespace, returns true if $relative_file is that namespace, or anything beneath it: Foo:: subsumes Foo::, Foo::Bar and Foo::Bar::, but not Foo.  For a package, returns true only for that package.

=item exists

Returns true if the package's file, or the namespace's directory, exists in the lib directory.

=back

=head1 SEE ALSO

L<App::perlc::Plugin>, for the hooks that are given it.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perlc/issues>.  Report security vulnerabilities as L<https://github.com/tmhall/perlc/security/policy> says.

=head1 SOURCE

L<https://github.com/tmhall/perlc>

=head1 AUTHOR

Miller Hall E<lt>tmhall@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Miller Hall E<lt>tmhall@cpan.orgE<gt>.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
