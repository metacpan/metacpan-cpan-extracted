package MojoX::Authentication::Model::SAML2::Hash;
{ our $VERSION = '0.104' }

use v5.24;
use Moo;
use experimental qw< signatures >;
use Storable qw< dclone >;
use Ouch qw< :trytiny_var >;
use namespace::clean;

has user_ttl     => (is => 'ro', required => 1);
has user_ttl_max => (is => 'ro', required => 1);
has _store => (is => 'ro', default => sub { return {} });

sub BUILD ($self, $args) {
   ouch 400, 'user_ttl_max must be greater than user_ttl'
      if $self->user_ttl_max <= $self->user_ttl;
}

sub get ($self, $key) {
   defined(my $rec = $self->_store->{$key}) or return;

   my $now = time();
   my $is_expired_loose  = $rec->{expire} <= $now;
   my $is_expired_strict = $rec->{created} + $self->user_ttl_max <= $now;
   if ($is_expired_loose || $is_expired_strict) {
      $self->wipe($key);
      return;
   }

   # advance "loose" expiration. This might well get past the hard one,
   # because we're checking both anyway
   $rec->{expire} = $now + $self->user_ttl;
   
   return dclone($rec->{data});
}

sub set ($self, $data, $key, $expire = undef) {
   my $store = $self->_store;

   # cleanup everything that already expired
   my $now = time();
   my $hard = $now - $self->user_ttl_max;
   my @expired = grep {
      ($store->{$_}{expire} <= $now) || ($store->{$_}{created} <= $hard)
   } keys($store->%*);
   delete $store->@{@expired};

   $store->{$key} = {
      data    => $data,
      created => $now,
      expire  => ($expire // $now + $self->user_ttl),
   };

   return $self;
}

sub wipe ($self, $key) {
   delete($self->_store->{$key});
   return $self;
}

1;
