package FakePg;

# Simulated Patroni cluster for unit tests: replaces
# DBD::Patroni::_discover_cluster and DBD::Patroni::_pg_connect so that
# DBI->connect("dbi:Patroni:...") works without PostgreSQL nor Patroni.
#
# Each node keeps a tiny "acct" table (id => bal). Handles implement the
# subset of the DBD::Pg API used by DBD::Patroni, with transactions
# (AutoCommit off, begin_work, BEGIN/COMMIT/ROLLBACK sent as SQL) and
# connection losses (kill_backends, node down).
#
# Supported SQL:
#   UPDATE acct SET bal = bal +|- N WHERE id = I
#   SELECT bal FROM acct WHERE id = I|?
#   SELECT id, bal FROM acct ORDER BY id
#   SELECT <integer>
#   SELECT pg_is_in_recovery()
#   SET application_name = 'x' / SHOW application_name
#   BEGIN | COMMIT | ROLLBACK (also with comments, AND CHAIN...)
#   RAISE <SQLSTATE> <message> (fails with that SQLSTATE and message)
# Anything else is a syntax error (SQLSTATE 42601).
#
# DBI->connect("dbi:Pg:...") is intercepted (other drivers are untouched),
# so DBD::Patroni::_pg_connect runs for real; the attributes it passes are
# recorded in @FakePg::connect_attrs and a "connected" callback is run like
# DBI does.

use strict;
use warnings;

use Scalar::Util qw(weaken);
use DBD::Patroni;

our %nodes;             # "host:port" => node
our $patroni_up;        # 0: the Patroni REST API is unreachable
our $discover_calls;    # number of _discover_cluster() calls
our @connect_log;       # "host:port" of each _pg_connect() call
our @topology;          # members returned by _discover_cluster()
our @connect_attrs;     # attributes of each dbi:Pg connection

sub reset {
    %nodes          = ();
    $patroni_up     = 1;
    $discover_calls = 0;
    @connect_log    = ();
    @connect_attrs  = ();
    @topology       = ();
    %DBD::Patroni::_cluster_cache = ();
    $DBD::Patroni::rr_idx = 0;
    return;
}

# add_node(host => 'pg1', port => 5432, role => 'leader')
sub add_node {
    my (%args) = @_;
    my $node = {
        host  => $args{host},
        port  => $args{port} // 5432,
        role  => $args{role} // 'replica',
        up    => 1,
        data  => { 1 => 100, 2 => 0 },
        conns => [],
        log   => [],
    };
    $nodes{"$node->{host}:$node->{port}"} = $node;
    return $node;
}

sub node { my ($host, $port) = @_; return $nodes{ "$host:" . ( $port // 5432 ) } }

# Topology reported by Patroni (by default the real roles of the nodes)
sub set_topology {
    my (@members) = @_;
    @topology = @members;
    return;
}

sub topology_from_nodes {
    @topology =
      map { { host => $_->{host}, port => $_->{port}, role => $_->{role} } }
      sort { $a->{host} cmp $b->{host} } values %nodes;
    return;
}

# Terminate every backend of a node (pg_terminate_backend)
sub kill_backends {
    my ($node) = @_;
    for my $conn ( grep { defined } @{ $node->{conns} } ) {
        $conn->{dead}    = 1;
        $conn->{pending} = [];
    }
    return;
}

sub node_down { my ($node) = @_; $node->{up} = 0; kill_backends($node); return }
sub node_up   { my ($node) = @_; $node->{up} = 1; return }

# Leader change: $old becomes a replica, $new the leader
sub failover {
    my ( $old, $new ) = @_;
    kill_backends($old);
    kill_backends($new);
    $old->{role} = 'replica';
    $new->{role} = 'leader';
    # The replica gets the leader's data (synchronous replication)
    $new->{data} = { %{ $old->{data} } };
    topology_from_nodes();
    return;
}

sub sum {
    my ($node) = @_;
    my $sum = 0;
    $sum += $_ for values %{ $node->{data} };
    return $sum;
}

sub install {
    no warnings 'redefine';
    *DBD::Patroni::_discover_cluster = sub {
        $discover_calls++;
        return unless $patroni_up;
        my ($leader) = grep { $_->{role} eq 'leader' } @topology;
        return unless $leader;
        return ( {%$leader},
            map { +{%$_} } grep { $_->{role} ne 'leader' } @topology );
    };
    my $dbi_connect = \&DBI::connect;
    *DBI::connect = sub {
        my ( $class, $dsn, $user, $pass, $attr ) = @_;
        goto &$dbi_connect unless $dsn =~ s/^dbi:Pg://;
        my ($host) = $dsn =~ /(?:^|;)host=([^;]+)/;
        my ($port) = $dsn =~ /(?:^|;)port=([^;]+)/;
        $port //= 5432;
        push @connect_log,   "$host:$port";
        push @connect_attrs, { %{ $attr || {} } };
        my $node = $nodes{"$host:$port"};
        return undef unless $node && $node->{up};
        my $dbh = FakePg::db->new( $node, $attr || {} );
        my $cb  = $attr->{Callbacks} && $attr->{Callbacks}{connected};
        $cb->( $dbh, "dbi:Pg:$dsn", $user, $pass, $attr ) if $cb;
        return $dbh;
    };
    return;
}

package FakePg::db;

use Scalar::Util qw(weaken);

sub new {
    my ( $class, $node, $attr ) = @_;
    my $self = bless {
        node       => $node,
        AutoCommit => exists $attr->{AutoCommit}
        ? ( $attr->{AutoCommit} ? 1 : 0 )
        : 1,
        Active     => 1,
        ActiveKids => 0,
        dead       => 0,
        settings   => {},
        pending => [],
        manual  => 0,
        begun   => 0,
        err     => undef,
        errstr  => undef,
        state   => '',
    }, $class;
    push @{ $node->{conns} }, $self;
    weaken( $node->{conns}[-1] );
    return $self;
}

sub err    { $_[0]{err} }
sub errstr { $_[0]{errstr} }
sub state  { $_[0]{state} }

sub _set_err {
    my ( $self, $err, $errstr, $state ) = @_;
    @$self{qw(err errstr state)} = ( $err, $errstr, $state );
    return undef;
}

sub _clear { @{ $_[0] }{qw(err errstr state)} = ( undef, undef, '' ) }

sub _alive {
    my $self = shift;
    return 1 if !$self->{dead} && $self->{Active} && $self->{node}{up};
    $self->{dead}    = 1;
    $self->{pending} = [];
    return 0;
}

sub _lost {
    my $self = shift;
    return $self->_set_err( 7,
        "server closed the connection unexpectedly\n"
          . "\tThis probably means the server terminated abnormally",
        '08000' );
}

sub _in_txn { my $self = shift; return !$self->{AutoCommit} || $self->{manual} }

sub _apply {
    my $self = shift;
    $self->{node}{data}{ $_->[0] } += $_->[1] for @{ $self->{pending} };
    $self->{pending} = [];
}

sub _bal {
    my ( $self, $id ) = @_;
    my $v = $self->{node}{data}{$id} // 0;
    $v += $_->[1] for grep { $_->[0] == $id } @{ $self->{pending} };
    return $v;
}

# Returns undef (error), a number (rows affected) or an arrayref of rows
sub _run {
    my ( $self, $sql, @bind ) = @_;
    $self->_clear;
    return $self->_lost unless $self->_alive;
    my $node = $self->{node};
    push @{ $node->{log} }, $sql;

    if ( $sql =~ /^\s*SELECT\s+pg_is_in_recovery\(\)/i ) {
        return [ [ $node->{role} eq 'replica' ? 1 : 0 ] ];
    }
    if ( $sql =~ /^\s*SELECT\s+bal\s+FROM\s+acct\s+WHERE\s+id\s*=\s*(\d+|\?)/i ) {
        my $id = $1;
        if ( $id eq '?' ) {
            return $self->_set_err( 7,
                'execute called with an unbound placeholder', '07002' )
              unless @bind && defined $bind[0];
            $id = $bind[0];
        }
        return [ [ $self->_bal($id) ] ];
    }
    if ( $sql =~ /^\s*SELECT\s+id\s*,\s*bal\s+FROM\s+acct\s+ORDER\s+BY\s+id/i ) {
        return [ map { [ $_, $self->_bal($_) ] }
              sort { $a <=> $b } keys %{ $node->{data} } ];
    }
    if ( $sql =~ /^\s*SET\s+application_name\s*=\s*'([^']*)'/i ) {
        $self->{settings}{application_name} = $1;
        return '0E0';
    }
    if ( $sql =~ /^\s*SHOW\s+application_name/i ) {
        return [ [ $self->{settings}{application_name} // '' ] ];
    }
    if ( $sql =~ /^\s*RAISE\s+(\w{5})\s+(.*)/is ) {
        return $self->_set_err( 7, "ERROR:  $2", $1 );
    }
    if ( $sql =~ /^\s*SELECT\s+(\d+)\s*$/i ) {
        return [ [$1] ];
    }
    if ( $sql =~
        /^\s*UPDATE\s+acct\s+SET\s+bal\s*=\s*bal\s*([+-])\s*(\d+)\s+WHERE\s+id\s*=\s*(\d+)/i
      )
    {
        return $self->_set_err( 7,
            'ERROR:  cannot execute UPDATE in a read-only transaction',
            '25006' )
          if $node->{role} eq 'replica';
        my ( $id, $delta ) = ( $3, $1 eq '-' ? -$2 : $2 );
        push @{ $self->{pending} }, [ $id, $delta ];
        $self->_apply unless $self->_in_txn;
        return 1;
    }
    # Transaction control (comments ignored, several statements allowed)
    ( my $ctl = $sql ) =~ s{/\*.*?\*/|--[^\n]*}{ }gs;
    if ( $ctl =~
/^\s*(?:(?:BEGIN|START\s+TRANSACTION|COMMIT|ROLLBACK|SELECT\s+\d+)(?:\s+AND\s+(?:NO\s+)?CHAIN)?\s*(?:;|$)\s*)+$/i
        && $ctl !~ /^\s*SELECT\s+\d+\s*$/i )
    {
        for my $stmt ( grep { /\S/ } split /;/, $ctl ) {
            next if $stmt =~ /^\s*SELECT/i;
            if ( $stmt =~ /^\s*(?:BEGIN|START)/i ) {
                $self->{manual} = 1;
                next;
            }
            if ( $stmt =~ /^\s*COMMIT/i ) { $self->_apply }
            else                         { $self->{pending} = [] }
            $self->{manual} = $stmt =~ /AND\s+CHAIN/i && $stmt !~ /NO\s+CHAIN/i ? 1 : 0;
        }
        return '0E0';
    }
    return $self->_set_err( 7, qq{ERROR:  syntax error at or near "$sql"},
        '42601' );
}

sub do {
    my ( $self, $sql, $attr, @bind ) = @_;
    my $r = $self->_run( $sql, @bind );
    return undef unless defined $r;
    return ref $r ? ( @$r ? scalar(@$r) : '0E0' ) : $r;
}

sub prepare {
    my ( $self, $sql ) = @_;
    $self->_clear;
    return $self->_set_err( 7, 'no connection to the server', '08000' )
      unless $self->{Active};
    return FakePg::st->new( $self, $sql );
}

sub selectrow_array {
    my ( $self, $sql ) = @_;
    my $r = $self->_run($sql);
    return unless ref $r && @$r;
    return @{ $r->[0] };
}

sub begin_work {
    my $self = shift;
    $self->_clear;
    return $self->_set_err( 1, 'Already in a transaction', '25000' )
      unless $self->{AutoCommit};
    $self->{AutoCommit} = 0;
    $self->{begun}      = 1;
    return 1;
}

sub _end_begun {
    my $self = shift;
    if ( $self->{begun} ) {
        $self->{AutoCommit} = 1;
        $self->{begun}      = 0;
    }
}

sub commit {
    my $self = shift;
    $self->_clear;
    return 1 if $self->{AutoCommit};    # "commit ineffective"
    return $self->_lost_end unless $self->_alive;
    $self->{node}{commits}++;
    $self->_apply;
    $self->_end_begun;
    return 1;
}

sub rollback {
    my $self = shift;
    $self->_clear;
    return 1 if $self->{AutoCommit};
    $self->{pending} = [];
    $self->{node}{rollbacks}++;
    return $self->_lost_end unless $self->_alive;
    $self->_end_begun;
    return 1;
}

# commit/rollback on a dead connection, like DBD::Pg: after begin_work they
# return true and set the error; with AutoCommit off they return false
sub _lost_end {
    my $self  = shift;
    my $begun = $self->{begun};
    $self->_end_begun;
    $self->_set_err( 7,
        'FATAL:  terminating connection due to administrator command',
        '08000' );
    return $begun ? 1 : undef;
}

sub disconnect {
    my $self = shift;
    $self->{Active}  = 0;
    $self->{pending} = [];
    return 1;
}

sub ping { return $_[0]->_alive ? 1 : 0 }

sub last_insert_id {
    my ( $self, undef, undef, $table ) = @_;
    $self->_clear;
    return 42 if ( $table // '' ) eq 'with_seq';
    return $self->_set_err( 7,
        qq{No suitable column found for last_insert_id of table "$table"},
        'HY000' );
}

sub get_info {
    my ( $self, $type ) = @_;
    $self->_clear;
    return 'FakePg' if $type == 17;
    return undef;
}

# Catalog methods must return real DBI statement handles
my $sponge;

sub table_info {
    my $self = shift;
    $self->_clear;
    $sponge ||= DBI->connect( 'dbi:Sponge:', '', '',
        { RaiseError => 0, PrintError => 0 } );
    return $sponge->prepare( 'table_info',
        { rows => [ [ undef, 'public', 'acct', 'TABLE' ] ],
          NAME => [qw(TABLE_CAT TABLE_SCHEM TABLE_NAME TABLE_TYPE)] } );
}

sub quote {
    my ( $self, $str ) = @_;
    $str =~ s/'/''/g;
    return "'$str'";
}

package FakePg::st;

sub new {
    my ( $class, $dbh, $sql ) = @_;
    my $self = bless {
        Database => $dbh,
        sql      => $sql,
        rows     => [],
        params   => {},
        Active   => 0,
    }, $class;
    push @{ $dbh->{ChildHandles} }, $self;
    Scalar::Util::weaken( $dbh->{ChildHandles}[-1] );
    return $self;
}

sub _active {
    my ( $self, $on ) = @_;
    return if ( $self->{Active} ? 1 : 0 ) == $on;
    $self->{Active} = $on;
    $self->{Database}{ActiveKids} += $on ? 1 : -1;
}

sub bind_param {
    my ( $self, $param, $value ) = @_;
    return $self->{Database}
      ->_set_err( 7, "Cannot bind unknown placeholder $param", 'HY000' )
      unless $param =~ /^\d+$/ && $param >= 1;
    $self->{params}{$param} = $value;
    return 1;
}

sub err    { $_[0]{Database}->err }
sub errstr { $_[0]{Database}->errstr }
sub state  { $_[0]{Database}->state }

sub execute {
    my ( $self, @bind ) = @_;
    $self->{executions}++;
    $self->_active(0);
    @bind = map { $self->{params}{$_} } sort keys %{ $self->{params} }
      unless @bind;
    my $r = $self->{Database}->_run( $self->{sql}, @bind );
    return undef unless defined $r;
    $self->{executed} = 1;
    if ( ref $r ) {
        $self->{rows}          = [@$r];
        $self->{NUM_OF_FIELDS} = @$r ? scalar @{ $r->[0] } : 1;
        $self->{NAME} = [ map { "col$_" } 1 .. $self->{NUM_OF_FIELDS} ];
        $self->_active(1) if @$r;
        return @$r ? scalar(@$r) : '0E0';
    }
    return $r;
}

sub fetchrow_arrayref {
    my $self = shift;
    $self->{Database}->_clear;
    return $self->{Database}->_set_err( 7, 'no statement executing', 'HY000' )
      unless $self->{executed};
    my $row = shift @{ $self->{rows} };
    $self->_active(0) unless @{ $self->{rows} };
    return $row;
}
*fetch = \&fetchrow_arrayref;

sub fetchrow_array {
    my $self = shift;
    my $row  = $self->fetchrow_arrayref or return;
    return @$row;
}

# Same semantics as DBI's generic implementation used by DBD::Pg
sub fetchall_arrayref {
    my ( $self, $slice, $max_rows ) = @_;
    $self->{Database}->_clear;
    return $self->{Database}->_set_err( 7, 'no statement executing', 'HY000' )
      unless $self->{executed};
    return undef if $max_rows && !$self->{Active};
    my @out;
    while ( !$max_rows || @out < $max_rows ) {
        my $row = $self->fetchrow_arrayref or last;
        push @out,
          ref $slice eq 'ARRAY' && @$slice ? [ @$row[@$slice] ] : [@$row];
    }
    $self->{fetchall_calls}++;
    return \@out;
}

sub fetchrow_hashref {
    my ( $self, $name ) = @_;
    my $row = $self->fetchrow_arrayref or return;
    my @names = @{ $self->{NAME} || [] };
    @names = map { uc } @names if ( $name // '' ) eq 'NAME_uc';
    my %h;
    @h{@names} = @$row;
    return \%h;
}

sub finish { $_[0]{rows} = []; $_[0]->_active(0); return 1 }

sub DESTROY { my $self = shift; $self->_active(0) if $self->{Database} }
sub rows   { return scalar @{ $_[0]{rows} } }

1;
