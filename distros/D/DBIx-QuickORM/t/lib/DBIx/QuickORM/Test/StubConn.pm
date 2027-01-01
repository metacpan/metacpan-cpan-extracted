package DBIx::QuickORM::Test::StubConn;
use strict;
use warnings;

# A stand-in connection for unit tests of the dialects' transaction methods. log() holds each call the dialect makes,
# with the handle's AutoCommit at that moment. A call whose text is a key of fail() dies instead.
sub new {
    my $class = shift;
    my $self  = bless {log => [], fail => {}, txns => []}, $class;
    $self->{dbh} = bless {conn => $self, AutoCommit => 1}, 'DBIx::QuickORM::Test::StubConn::DBH';
    return $self;
}

sub log  { $_[0]->{log} }
sub fail { $_[0]->{fail} }
sub dbh  { $_[0]->{dbh} }
sub txns { $_[0]->{txns} }

sub record {
    my $self = shift;
    my ($what) = @_;
    push @{$self->{log}} => "$what (AutoCommit $self->{dbh}->{AutoCommit})";
    die "$what refused\n" if $self->{fail}->{$what};
    return 1;
}

sub guard_statement { $_[0]->record("guard $_[1]") }
sub lose_session    { $_[0]->record('lose session') }

# A call with prepare attributes is logged as "SQL {attr,...}".
sub record_sql {
    my $self = shift;
    my ($sql, $attrs) = @_;
    return $self->record($attrs ? "$sql {" . join(',' => sort keys %$attrs) . "}" : $sql);
}

sub do {
    my $self = shift;
    my ($sql, undef, %opts) = @_;
    return $self->record_sql($sql, $opts{attrs});
}

sub execute {
    my $self = shift;
    my (undef, $sql, undef, $attrs) = @_;
    $self->record_sql($sql, $attrs);
    return bless {conn => $self}, 'DBIx::QuickORM::Test::StubConn::STH';
}

package DBIx::QuickORM::Test::StubConn::DBH;

sub commit   { $_[0]->{conn}->record('commit()') }
sub rollback { $_[0]->{conn}->record('rollback()') }
sub ping     { 1 }
sub errstr   { 'driver error' }
sub prepare  { bless {conn => $_[0]->{conn}, sql => $_[1], attrs => $_[2]}, 'DBIx::QuickORM::Test::StubConn::STH' }

sub func {
    my $self = shift;
    my $name = pop;
    my %args = @_;
    my $text = "$name(" . join(' ' => map { ref($_) ? join(',' => @$_) : $_ } %args) . ")";
    return eval { $self->{conn}->record($text) } ? 1 : 0;
}

package DBIx::QuickORM::Test::StubConn::STH;

sub execute { $_[0]->{conn}->record_sql("execute $_[0]->{sql}", $_[0]->{attrs}) }

1;
