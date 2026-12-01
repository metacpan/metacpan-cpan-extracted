package MojoX::Authentication::Model::SAML2::Db;
{ our $VERSION = '0.102' }

use v5.24;
use Moo;
use experimental qw< signatures >;
use English;
use JSON::PP qw< encode_json decode_json >;
use constant DEFAULT_TABLE => 'logged_in';
use Ouch qw< :trytiny_var >;
use namespace::clean;

with 'MojoX::Authentication::Model::Role::MojoDbWrap';

has table => (is => 'ro', default => DEFAULT_TABLE);

sub BUILD ($self, $args) {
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
   my $record = $res->hash // return;
   return decode_json($record->{data}) if $record->{expire} > time();
   $self->wipe($key);
   return;
}

sub set ($self, $data, $key, $expire) {
   my $table = $self->table;
   my $wmdb = $self->wmdb;
   $wmdb->db->delete($table, { expire => { '<=', time() } });
   $wmdb->upsert([$table, 'k'],
      {
         k => $key,
         expire => $expire,
         data => encode_json($data)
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
      k      TEXT UNIQUE NOT NULL,
      expire BIGINT,
      data   TEXT
   )
END

      'mojo::sqlite' => <<'END',
   (
      k      TEXT UNIQUE NOT NULL,
      expire INTEGER,
      data   TEXT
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
