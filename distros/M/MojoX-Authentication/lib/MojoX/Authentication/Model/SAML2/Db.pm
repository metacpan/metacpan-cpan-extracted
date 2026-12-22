package MojoX::Authentication::Model::SAML2::Db;
{ our $VERSION = '0.104' }

use v5.24;
use Moo;
use experimental qw< signatures >;
use English;
use JSON::PP qw< encode_json decode_json >;
use Ouch qw< :trytiny_var >;

# default table to look for logged-in users
use constant DEFAULT_TABLE => 'logged_in';

# default value for minimum refresh. Anything below one minute is skipped
# by default...
use constant MIN_REFRESH_S => 60;

use namespace::clean;

with 'MojoX::Authentication::Model::Role::MojoDbWrap';

has user_ttl     => (is => 'ro', required => 1);
has user_ttl_max => (is => 'ro', required => 1);

has table => (is => 'ro', default => DEFAULT_TABLE);

# do *NOT* update the cache if it's less seconds ahead of the current
# value. This avoids hammering the database at each access while still
# letting sessions go reasonably ahead.
has min_refresh_s => (is => 'ro', default => MIN_REFRESH_S);

sub BUILD ($self, $args) {
   ouch 400, 'user_ttl_max must be greater than user_ttl'
      if $self->user_ttl_max <= $self->user_ttl;
   ouch 400, 'user_ttl must be greater than min_refresh_s'
      if $self->user_ttl <= $self->min_refresh_s;
   if (my $auto = (exists($args->{auto}) ? $args->{auto} : 1)) {
      my @args =
           $auto =~ m{\A\s*CREATE}imxs ? $auto
         : $auto == 1 ? ()
         : ouch 400, 'unsupported value for constructor option "auto"';
      $self->create_table_if_not_exists(@args);
   }
}

sub get ($self, $key) {
   my $res = $self->wmdb->db->select($self->table, '*', { k => $key });
   my $rec = $res->hash // return;

   my $now = time();
   my $is_expired_loose  = $rec->{expire} <= $now;
   my $is_expired_strict = $rec->{created} + $self->user_ttl_max <= $now;
   if ($is_expired_loose || $is_expired_strict) {
      $self->wipe($key);
      return;
   }

   # refresh "loose" expiration if allowed
   my $new_expire = $now + $self->user_ttl;
   $self->wmdb->db->update(
      $self->table,
      { expire => $new_expire },
      { k => $key }
   ) if $new_expire - $rec->{expire} >= $self->min_refresh_s;

   return decode_json($rec->{data});
}

sub set ($self, $data, $key, $expire = undef) {
   my $table = $self->table;
   my $wmdb = $self->wmdb;
   my $now = time();
   my $hard = $now - $self->user_ttl_max;
   $wmdb->db->delete($table, {
      -or => [
         { expire  => { '<=', $now  } },
         { created => { '<=', $hard } }, # hard limit
      ]
   });
   $wmdb->upsert([$table, 'k'],
      {
         k       => $key,
         data    => encode_json($data),
         created => $now,
         expire  => ($expire // $now + $self->user_ttl),
      },
      { conflicting => 'k' },
   );
   return $self;
}

sub wipe ($self, $key) {
   $self->wmdb->db->delete($self->table, { k => $key });
   return $self;
}

sub create_table_query ($self, $engine = undef) {
   state $definition_for = {
      'mojo::pg' => <<'END',
   (
      k       TEXT UNIQUE NOT NULL,
      created BIGINT,
      expire  BIGINT,
      data    TEXT
   )
END

      'mojo::sqlite' => <<'END',
   (
      k       TEXT UNIQUE NOT NULL,
      created INTEGER,
      expire  INTEGER,
      data    TEXT
   )
END
   };
   if (! $definition_for->{pg}) {
      $definition_for->{$_} = $definition_for->{'mojo::pg'}
         for qw< pg postgres postgresql >;
      $definition_for->{sqlite} = $definition_for->{'mojo::sqlite'};
   }
   $engine //= ref($self->wmdb->mdb);
   my $definition = $definition_for->{lc($engine)} or return undef;
   my @parts = split m{\.}mxs, $self->table;
   my $qtable = $self->wmdb->db->dbh->quote_identifier(undef, @parts);
   return join(' ', 'CREATE TABLE', $qtable, $definition);
}

sub create_table_if_not_exists ($self, $create_query = undef) {
   $create_query //= $self->create_table_query
      // ouch 400, 'unsupported engine and no query received';
   $create_query =~
      s{\A \s* CREATE \s+ TABLE (?: \s+ IF \s+ NOT \s+ EXISTS )? \s+}
       {CREATE TABLE IF NOT EXISTS }imxs
      or ouch 400, 'unsupported table creation query';
   local $EVAL_ERROR;
   eval { $self->wmdb->db->query($create_query); 1 }
      or $self->wmdb->db->query($create_query);
   return $self;
}

1;
