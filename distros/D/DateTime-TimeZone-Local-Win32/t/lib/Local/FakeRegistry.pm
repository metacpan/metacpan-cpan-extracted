package Local::FakeRegistry;

# Test helper, not installed. An in-memory stand-in for the small part of
# Win32::TieRegistry (with Delimiter => '/') that
# DateTime::TimeZone::Local::Win32 uses: Open(), SubKeyNames() and hash
# access, where 'Sub/Key/' is a subkey, '/Name' is a value and 'Key/Name' is
# the value Name of the subkey Key.
#
# Loading this file also makes DateTime::TimeZone::Local::Win32 loadable
# where it otherwise is not: away from Windows, and on Windows before
# DateTime::TimeZone is installed (DateTime::TimeZone lists this distribution
# as a prerequisite on Windows, so this distribution is installed first).
# Test helper only: it is in t/lib, so it is never installed.

use strict;
use warnings;

use Exporter 5.57 qw( import );

our @EXPORT_OK
    = qw( fake_registry have_datetime_timezone why_no_datetime_timezone );

my ( $HaveDateTimeTimeZone, $WhyNot );

BEGIN {
    ## no critic (TestingAndDebugging::ProhibitNoStrict)
    no strict 'refs';

    # Not on Windows: provide just enough of Win32::TieRegistry's import for
    # the module to compile.
    unless ( eval { require Win32::TieRegistry; 1 } ) {

        # On Windows the real module must load: a stand-in would hide a
        # broken installation.
        die $@ if $^O eq 'MSWin32';

        $INC{'Win32/TieRegistry.pm'} = __FILE__;
        ${'Win32::TieRegistry::VERSION'} = '0.27';
        *{'Win32::TieRegistry::import'} = sub {
            my $caller = caller;
            *{"${caller}::KEY_READ"} = sub () {0x20019};
            *{"${caller}::Registry"} = \${"${caller}::Registry"};
        };
    }

    # Loading a time zone needs DateTime as well as DateTime::TimeZone.
    $HaveDateTimeTimeZone = eval {
        require DateTime;
        require DateTime::TimeZone::Local;
        1;
    };
    ( $WhyNot = $@ ) =~ s/(?: in \@INC|\n).*//s unless $HaveDateTimeTimeZone;

    # DateTime::TimeZone is not installed yet, or does not load: provide the
    # one base class method FromRegistry calls, so that the module loads.
    # (A failed require leaves a read-only %INC entry; delete it first.)
    unless ( $HaveDateTimeTimeZone
        || eval { require DateTime::TimeZone::Local; 1 } ) {
        delete $INC{'DateTime/TimeZone/Local.pm'};
        $INC{'DateTime/TimeZone/Local.pm'} = __FILE__;
        *{'DateTime::TimeZone::Local::_IsValidName'}
            = sub { defined $_[1] && $_[1] =~ m{^[\w/\-\+]+$} }
            unless defined &{'DateTime::TimeZone::Local::_IsValidName'};
    }
}

sub have_datetime_timezone { return $HaveDateTimeTimeZone }

# The first line of the reason, when have_datetime_timezone() is false.
sub why_no_datetime_timezone { return $WhyNot }

# Builds a fake registry from 'path under HKEY_LOCAL_MACHINE' => { ... }
# pairs. In the hash, a hash reference is a subkey and a string is a value.
# With no arguments, HKEY_LOCAL_MACHINE itself cannot be opened.
sub fake_registry {
    my %paths = @_;

    return __PACKAGE__->new( {} ) unless %paths;

    my %lmachine;
    foreach my $path ( keys %paths ) {
        my $node = \%lmachine;
        $node = $node->{$_} ||= {} for split m{/}, $path;
        %{$node} = %{ $paths{$path} };
    }

    return __PACKAGE__->new( { LMachine => \%lmachine } );
}

sub new {
    my ( $class, $node ) = @_;

    tie( my %key, $class, $node );

    return bless \%key, $class;
}

sub TIEHASH {
    my ( $class, $node ) = @_;

    return bless { node => $node }, $class;
}

sub _node {
    my $self = shift;

    return ( tied %{$self} || $self )->{node};
}

sub Open {
    my ( $self, $path ) = @_;

    $path .= q{/} unless $path =~ m{/\z};

    return $self->FETCH($path);
}

sub SubKeyNames {
    my $self = shift;

    my $node = $self->_node();

    return sort grep { ref $node->{$_} } keys %{$node};
}

sub FETCH {
    my ( $self, $entry ) = @_;

    my $node = $self->_node();

    if ( $entry =~ s{\A/}{} ) {    # '/Name' is always a value
        return ref $node->{$entry} ? undef : $node->{$entry};
    }

    my $want_key = $entry =~ s{/\z}{};
    my @parts    = split m{/}, $entry;
    my $last     = pop @parts;

    foreach my $part (@parts) {
        $node = $node->{$part};
        return undef unless ref $node;
    }

    my $found = $node->{$last};

    return ref($self)->new($found) if ref $found;
    return $want_key ? undef : $found;
}

1;
