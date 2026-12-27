package App::perlc::Plugin::IsolatedNamespace;

use strict;
use warnings;

use App::perlc::RelativeFile;
use App::perlc::Util qw(
    lazy_longmess
    perl_file_to_pkg
);

use parent 'App::perlc::Plugin';

# Each config a namespace in lib dir the rest mustn't use, such as a QA dir only
# for QA scripts, or one microservice's code.  Checked after everything outside;
# anything in it already loaded by other code is an error.  With
# require_override, also any require of it while checking code outside it.

# App::perlc::RelativeFile of each config, once each
sub isolated {
    my $self = shift;

    return $self->{isolated} ||= [];
}

# True: also catch use of an isolated namespace as it happens, by overriding
# CORE::GLOBAL::require
sub require_override {
    my ( $self, @require_override ) = @_;

    if (@require_override) {
        ( $self->{require_override} ) = @require_override;
    }

    return $self->{require_override};
}

# Validated as each added (a RelativeFile must exist).  Always a namespace:
# Foo::QA is Foo::QA::, Foo/QA is Foo/QA/; a .pm file is an error
sub build_add_config {
    my ( $self, $isolated ) = @_;

    my $relative_file = App::perlc::RelativeFile->new(
        option       => '--isolated-namespace',
        value        => $isolated,
        is_namespace => 1,
    );

    # Once each, as on_build_sort counts them
    my ($already_isolated) = grep { $_->pkg eq $relative_file->pkg } @{ $self->isolated };

    if ( !$already_isolated ) {
        push @{ $self->isolated }, $relative_file;
    }

    return $self->SUPER::build_add_config($isolated);
}

# Ahead of other orderings, as isolation is a requirement
sub build_sort_priority {
    return 100;
}

# Isolated after everything outside.  A count, so one isolated inside another is
# after the rest of that one.
sub on_build_sort {
    my ( $self, $relative_file_a, $relative_file_b ) = @_;

    my $isolated_count_a = grep { $_->subsumes($relative_file_a) } @{ $self->isolated };
    my $isolated_count_b = grep { $_->subsumes($relative_file_b) } @{ $self->isolated };

    my $isolated_count_cmp = $isolated_count_a <=> $isolated_count_b;

    return $isolated_count_cmp;
}

# Nothing in an isolated namespace may load before it starts.  Without
# require_override, the error suggests it, to find who used it.  With it,
# on_runtime_require would have failed first, unless loaded before the
# override (-M, PERL5OPT), so no hint.
sub on_runtime_namespace_start {
    my ( $self, $namespace ) = @_;

    my ($isolated_namespace) = grep { $_->pkg eq $namespace->pkg } @{ $self->isolated }
        or return;

    my $isolated_namespace_name = $isolated_namespace->pkg;
    my $file                    = $isolated_namespace->file;

    if ( my @loaded = sort grep { index( $_, "$file/" ) == 0 } keys %INC ) {
        my $loaded_pkgs = join "\n    ", map { perl_file_to_pkg($_) } @loaded;

        my $require_hint
            = $self->require_override ? '' : "Rerun with --isolated-namespace-require to see the code that used it.\n";

        die "--isolated-namespace $isolated_namespace_name was incorrectly loaded by other code.\n"
            . "Only code in $isolated_namespace_name may use it.  Loaded:\n"
            . "    $loaded_pkgs\n"
            . $require_hint;
    }

    return;
}

# on_runtime_require only with require_override, so perlc overrides
# CORE::GLOBAL::require only then
sub runtime_hooks {
    my $self = shift;

    my @runtime_hooks = grep { $_ ne 'on_runtime_require' || $self->require_override } $self->SUPER::runtime_hooks;

    return @runtime_hooks;
}

# With require_override.  A file in an isolated namespace required while the
# generated script checks a package outside it, or before it checks any, such as
# during --setup-do: other code uses it, the stack says which.  Only the
# package being checked decides, so code outside each isolated namespace must
# be checked first, as on_build_sort does.  Code requiring it may catch the
# error, so on_runtime_postprocess_use dies with the first again.
sub on_runtime_require {
    my ( $self, $file_being_checked, $required_file ) = @_;

    for my $isolated_namespace ( grep { $_->subsumes($required_file) } @{ $self->isolated } ) {
        next if $file_being_checked && $isolated_namespace->subsumes($file_being_checked);

        my $isolated_namespace_name = $isolated_namespace->pkg;

        my $when
            = $file_being_checked
            ? "while checking @{[ $file_being_checked->pkg ]}"
            : 'before any package was checked';

        my $isolated_use_message = "--isolated-namespace $isolated_namespace_name was used by other code, $when.\n"
            . "Only code in $isolated_namespace_name may use it.  Required @{[ $required_file->pkg ]}";

        my $isolated_use_error = do {
            # Report at the require, not in the hook or Runtime calling it
            ## no critic (ProhibitPackageVars) Carp's documented way to skip frames
            local $Carp::Internal{ +__PACKAGE__ } = 1;
            local $Carp::Internal{'App::perlc::Runtime'} = 1;
            ## use critic

            lazy_longmess($isolated_use_message);
        };

        $self->{first_isolated_use_error} ||= $isolated_use_error;

        die $isolated_use_error;
    }

    return;
}

# Still running after on_runtime_require died: something caught its error, such
# as an eval around the require
sub on_runtime_postprocess_use {
    my $self = shift;

    if ( my $caught_error = $self->{first_isolated_use_error} ) {
        die $caught_error;
    }

    return;
}

1;

__END__
