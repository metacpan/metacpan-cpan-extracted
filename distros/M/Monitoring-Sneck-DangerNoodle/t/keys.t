#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use JSON;
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;
use Monitoring::Sneck::DangerNoodle::Keys;
use Monitoring::Sneck::DangerNoodle::Schema;
use Monitoring::Sneck::DangerNoodle::App;

if ( !grep { -x "$_/ssh-keygen" } split( /:/, $ENV{PATH} // '' ) ) {
    plan skip_all => 'ssh-keygen not found';
}

my $signer = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::KEY_NAMESPACE );
my $dir = tempdir( CLEANUP => 1 );
foreach my $key ( [ 'jdoe', 'ed25519', 256 ], [ 'asmith', 'ed25519', 256 ], )
{
    my ( $name, $type, $bits ) = @{$key};
    system( 'ssh-keygen', '-q', '-t', $type, '-b', $bits, '-N', '', '-C',
        $name . '@example.org',
        '-f', "$dir/$name" );
}
my $public = sub {
    open( my $fh, '<', "$dir/$_[0].pub" ) or die $OS_ERROR;
    my $text = <$fh>;
    close($fh);
    return $text;
};
my $info = $signer->key_info( $public->('jdoe') );

# the challenge flow, against a fake table
my $schema = FakeSchema->new;
my $keys =
  Monitoring::Sneck::DangerNoodle::Keys->new( schema => $schema, config => {} );
my $prove = sub {
    my ( $challenge, $key_name ) = @_;
    return $signer->sign_string( $challenge->{challenge}, "$dir/$key_name" );
};
my $challenge = $keys->challenge(
    user       => 'jdoe',
    action     => 'add',
    public_key => $public->('jdoe')
);
my $decoded = JSON->new->decode( $challenge->{challenge} );
is( $decoded->{user},        'jdoe',               'challenge for the user' );
is( $decoded->{fingerprint}, $info->{fingerprint}, 'challenge for the key' );
ok(
    !eval {
        $keys->add(
            user         => 'jdoe',
            challenge_id => $challenge->{id},
            signature    => $prove->( $challenge, 'asmith' )
        );
        1;
    },
    'signed by another key refused'
);
ok(
    !eval {
        $keys->add(
            user         => 'jdoe',
            challenge_id => $challenge->{id},
            signature    => $prove->( $challenge, 'jdoe' )
        );
        1;
    },
    'a challenge is only good once'
);
$challenge = $keys->challenge(
    user       => 'jdoe',
    action     => 'add',
    public_key => $public->('jdoe')
);
ok(
    !eval {
        $keys->add(
            user         => 'jdoe',
            challenge_id => $challenge->{id},
            signature    => Crypt::JSON::Sign->new(
                namespace => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE
              )->sign_string( $challenge->{challenge}, "$dir/jdoe" )
        );
        1;
    },
    'a job signature is no proof'
);
$challenge = $keys->challenge(
    user       => 'jdoe',
    action     => 'add',
    public_key => $public->('jdoe')
);
ok(
    !eval {
        $keys->add(
            user         => 'asmith',
            challenge_id => $challenge->{id},
            signature    => $prove->( $challenge, 'jdoe' )
        );
        1;
    },
    'challenge for another user refused'
);
$challenge = $keys->challenge(
    user       => 'jdoe',
    action     => 'add',
    public_key => $public->('jdoe')
);
my $row = $keys->add(
    user         => 'jdoe',
    who          => 'nss:jdoe',
    challenge_id => $challenge->{id},
    signature    => $prove->( $challenge, 'jdoe' )
);
is( $row->user_name, 'jdoe',             'added' );
is( $row->comment,   'jdoe@example.org', 'comment from the key' );
ok(
    !eval {
        $keys->challenge(
            user       => 'asmith',
            action     => 'add',
            public_key => $public->('jdoe')
        );
        1;
    },
    'someone else\'s key refused'
);
like( $EVAL_ERROR, qr/already another user/, 'says so' );
ok(
    !eval {
        $keys->challenge(
            user   => 'asmith',
            action => 'remove',
            key    => $info->{fingerprint}
        );
        1;
    },
    'only your own keys can be removed with proof'
);
$challenge = $keys->challenge(
    user   => 'jdoe',
    action => 'remove',
    key    => $info->{fingerprint}
);
is(
    $keys->remove(
        user         => 'jdoe',
        challenge_id => $challenge->{id},
        signature    => $prove->( $challenge, 'jdoe' )
    ),
    $info->{fingerprint},
    'removed with proof'
);
ok( !eval { $keys->find( $info->{fingerprint} ); 1 }, 'gone' );
ok(
    !eval {
        $keys->challenge(
            user       => undef,
            action     => 'add',
            public_key => $public->('jdoe')
        );
        1;
    },
    'keys need a user name'
);

# the CLI
my $app = Monitoring::Sneck::DangerNoodle::App->new;
my ($command) = $app->prepare_command('key');
no warnings qw(redefine once);
local *Monitoring::Sneck::DangerNoodle::App::Command::key::call = sub {
    my ( $self, $name, $args ) = @_;
    return $keys->challenge( user => 'jdoe', %{$args} )
      if $name eq 'key.challenge';
    if ( $name eq 'key.add' ) {
        my $added = $keys->add( user => 'jdoe', %{$args} );
        return { row =>
              { map { $_ => $added->$_ } qw(key_type fingerprint user_name) } };
    }
    return { removed => $keys->remove( user => 'jdoe', %{$args} ) }
      if $name eq 'key.remove';
    die( 'unexpected ' . $name );
}; ## end *Monitoring::Sneck::DangerNoodle::App::Command::key::call = sub
open( my $stdout, '>', \my $printed ) or die $OS_ERROR;
my $old = select($stdout);
$command->action_add( { key_path => "$dir/jdoe" } );
$command->action_remove( { key_path => "$dir/jdoe.pub" } );
select($old);
my $expected_output
  = 'added ED25519 key '
  . $info->{fingerprint}
  . " for jdoe\n"
  . 'removed key '
  . $info->{fingerprint} . "\n";
is( $printed, $expected_output, 'key add and remove via the CLI with a key file' );

# the same via ssh-agent, which is the normal way
SKIP: {
    skip( 'ssh-agent or ssh-add not found', 1 )
      if !grep { -x "$_/ssh-agent" && -x "$_/ssh-add" } split( /:/, $ENV{PATH} // '' );
    my $agent_output = `ssh-agent -s 2>/dev/null` // '';
    my ($sock)      = $agent_output =~ /SSH_AUTH_SOCK=([^;\s]+);/;
    my ($agent_pid) = $agent_output =~ /SSH_AGENT_PID=([0-9]+);/;
    skip( 'ssh-agent did not start', 1 ) if !defined($sock) || !defined($agent_pid);
    local $ENV{SSH_AUTH_SOCK} = $sock;
    system("ssh-add '$dir/jdoe' >/dev/null 2>&1") == 0 or die('ssh-add failed');
    $printed = '';
    open( $stdout, '>', \$printed ) or die $OS_ERROR;
    $old = select($stdout);
    $command->action_add( {} );
    $command->action_remove( {} );
    select($old);
    kill( 'TERM', $agent_pid );
    is( $printed, $expected_output, 'key add and remove via the CLI with ssh-agent' );
}

done_testing;

# Just enough of the schema for Monitoring::Sneck::DangerNoodle::Keys.
package FakeSchema;
sub new            { return bless { rows => [] }, $_[0] }
sub resultset      { return FakeResultSet->new( $_[0] ) }
sub txn_do         { return $_[1]->() }
sub set_changed_by { return }
# The real one, on top of this txn_do.
sub txn_by { return Monitoring::Sneck::DangerNoodle::Schema::txn_by(@_) }

package FakeResultSet;
sub new { return bless { schema => $_[1] }, $_[0] }

sub find {
    my ( $self, $query ) = @_;
    foreach my $row ( @{ $self->{schema}{rows} } ) {
        if ( ref($query) ) {
            return $row if $row->fingerprint eq $query->{fingerprint};
        }
        elsif ( $row->id == $query ) {
            return $row;
        }
    }
    return undef;
}

sub create {
    my ( $self, $values ) = @_;
    my $row = FakeRow->new(
        { %{$values}, id => scalar( @{ $self->{schema}{rows} } ) + 1 },
        $self->{schema} );
    push( @{ $self->{schema}{rows} }, $row );
    return $row;
}

package FakeRow;
sub new             { return bless { values => $_[1], schema => $_[2] }, $_[0] }
sub discard_changes { return }

sub delete {
    my ($self) = @_;
    $self->{schema}{rows} = [ grep { $_ != $self } @{ $self->{schema}{rows} } ];
    return;
}

BEGIN {
    foreach my $column (
        qw(id user_name public_key fingerprint key_type bits comment valid_before added_by)
      )
    {
        no strict 'refs';
        *{$column} = sub { return $_[0]{values}{$column} };
    }
}
