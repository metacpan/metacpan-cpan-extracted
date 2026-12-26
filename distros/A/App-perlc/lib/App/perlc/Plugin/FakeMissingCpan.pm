package App::perlc::Plugin::FakeMissingCpan;

use strict;
use warnings;

use App::perlc::LibPath;
use App::perlc::Util qw(
    perl_pkg_to_file
    perl_quote
);

use parent 'App::perlc::Plugin';

# Each config a CPAN package to fake, so a new dependency not yet installed
# doesn't break the compile check.  Fake ignores import and method calls,
# constructs empty objects, warns on each use.

# Silence warnings when a faked package used
sub quiet {
    my ( $self, @quiet ) = @_;

    if (@quiet) {
        ( $self->{quiet} ) = @quiet;
    }

    return $self->{quiet};
}

# Validate each package as added, so a bad option fails before generated script
# built
sub build_add_config {
    my ( $self, $pkg ) = @_;

    if ( $pkg !~ /\A[A-Za-z_]\w*(?:::\w+)*\z/x ) {
        $self->throw_usage_error("--fake-missing-cpan $pkg is not a package name");
    }

    # Only packages outside the lib dir may be faked, including any within one of
    # its top-level namespaces
    my $lib_path    = App::perlc::LibPath::lib_path();
    my ($top_level) = split /::/, $pkg;

    if (   -e "$lib_path/@{[ perl_pkg_to_file($pkg) ]}"
        || -d "$lib_path/$top_level"
        || -f "$lib_path/$top_level.pm" )
    {
        $self->throw_usage_error(
            "--fake-missing-cpan $pkg is within a namespace of the lib directory, only CPAN modules may be faked");
    }

    return $self->SUPER::build_add_config($pkg);
}

# Define fakes before any package used
sub on_runtime_setup {
    my $self = shift;

    my %is_seen;

    for my $pkg ( grep { !$is_seen{$_}++ } @{ $self->config } ) {
        $self->fake_package($pkg);
    }

    return;
}

sub fake_package {
    my ( $self, $pkg ) = @_;

    my $file  = perl_pkg_to_file($pkg);
    my $quiet = $self->quiet ? 1 : 0;

    # build_add_config validated the package name, so safe to interpolate
    my $code = <<"END_OF_FAKE";
package $pkg;

sub _shortmess {
    return if $quiet;
    my \$msg = shift;
    my ( \$pkg, \$file, \$line ) = caller(1);
    warn "        warning: \$msg at \$pkg line \$line\\n";
}

sub import {
    _shortmess( @{[ perl_quote("Ignoring use of $pkg") ]} );
}

sub new {
    _shortmess( @{[ perl_quote("Faking constructor $pkg->new()") ]} );
    return bless {}, @{[ perl_quote($pkg) ]};
}

sub DESTROY {
}

# Pass any version check in a use: UNIVERSAL's would die, and AUTOLOAD never
# sees the call.  No warning, import gives one
sub VERSION {
}

our \$AUTOLOAD;
sub AUTOLOAD {
    _shortmess("Ignoring call to \$AUTOLOAD");
}

\$INC{@{[ perl_quote($file) ]}} = 'fake_inc';

1;
END_OF_FAKE

    eval $code or die "Unable to fake --fake-missing-cpan $pkg: $@";    ## no critic (ProhibitStringyEval)

    return;
}

1;

__END__
