package DBFailureProxy;
use v5.36;

# Thin pass-through wrapper around a real DBI handle, for forcing one
# specific SQL statement to fail on demand. A disconnected handle (the
# simpler alternative used elsewhere) fails every query identically,
# which doesn't work when the code path under test needs some earlier
# query on the same handle to still succeed (e.g. an administrator-status
# check) before reaching the statement whose failure is actually being
# exercised.
#
# Usage:
#   local $concierge->{db} = DBFailureProxy->new($concierge->{db});
#   $concierge->{db}{fail_prepare} = qr/INSERT INTO administrators/;
#   ... exercise the failure ...
#   # original handle is restored automatically when the enclosing
#   # block (e.g. a subtest) ends, since `local` unwinds on scope exit.

sub new ($class, $dbh) {
    return bless {
        dbh          => $dbh,
        fail_prepare => undef,   # regex: prepare() returns undef if SQL matches
        fail_execute => undef,   # regex: the returned sth's execute() always fails if SQL matches
        fail_do      => undef,   # regex: do() returns 0 if SQL matches
    }, $class;
}

sub prepare ($self, $sql, @rest) {
    return undef if $self->{fail_prepare} && $sql =~ $self->{fail_prepare};
    my $sth = $self->{dbh}->prepare($sql, @rest);
    return $sth unless $sth && $self->{fail_execute} && $sql =~ $self->{fail_execute};
    return DBFailureProxy::FailingSth->new($sth);
}

sub do ($self, $sql, @rest) {
    return 0 if $self->{fail_do} && $sql =~ $self->{fail_do};
    return $self->{dbh}->do($sql, @rest);
}

sub errstr ($self) {
    return $self->{dbh}->errstr // 'simulated failure (DBFailureProxy)';
}

our $AUTOLOAD;
sub AUTOLOAD ($self, @args) {
    (my $name = $AUTOLOAD) =~ s/.*:://;
    return if $name eq 'DESTROY';
    return $self->{dbh}->$name(@args);
}

package DBFailureProxy::FailingSth;
use v5.36;

sub new ($class, $sth) {
    return bless { sth => $sth }, $class;
}

sub execute { return 0 }

sub errstr ($self) {
    return $self->{sth}->errstr // 'simulated execute failure (DBFailureProxy)';
}

our $AUTOLOAD;
sub AUTOLOAD ($self, @args) {
    (my $name = $AUTOLOAD) =~ s/.*:://;
    return if $name eq 'DESTROY';
    return $self->{sth}->$name(@args);
}

1;
