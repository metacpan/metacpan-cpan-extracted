package PDL::ML::Serve::LogitProcessor;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.017';

sub new {
  my ($class, %args) = @_;
  return bless \%args, $class;
}

sub mask_logits {
  my ($self, $logits, $seen_tokens) = @_;
  croak ref($self) . ' must implement mask_logits($logits, $seen_tokens)';
}

package PDL::ML::Serve::LogitProcessor::TokenBanlist;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);

our @ISA     = ('PDL::ML::Serve::LogitProcessor');
our $VERSION = '0.017';

sub new {
  my ($class, %args) = @_;
  my $banned = $args{banned_ids} || [];
  croak 'banned_ids must be an arrayref' unless ref($banned) eq 'ARRAY';
  return bless { banned_ids => [ @{$banned} ] }, $class;
}

sub mask_logits {
  my ($self, $logits, $seen_tokens) = @_;
  my $neg_inf = -9**9**9;
  my $n       = $logits->nelem;
  for my $id (@{ $self->{banned_ids} }) {
    next if !defined($id) || $id < 0 || $id >= $n;
    $logits->set($id, $neg_inf);
  }
  return $logits;
}

1;

__END__

=head1 NAME

PDL::ML::Serve::LogitProcessor - Base interface and built-in token-banlist processor for sample_logits

=head1 SYNOPSIS

    use PDL::ML::Serve;
    use PDL::ML::Serve::LogitProcessor;

    my $ban = PDL::ML::Serve::LogitProcessor::TokenBanlist->new(
      banned_ids => [ 0, 2 ],
    );
    my $tok = PDL::ML::Serve->sample_logits($logits, logit_processor => $ban);

=head1 DESCRIPTION

Defines the C<mask_logits($logits, $seen_tokens)> interface consumed by
C<PDL::ML::Serve-E<gt>sample_logits()> and ships a built-in
C<PDL::ML::Serve::LogitProcessor::TokenBanlist> implementation.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors. Same terms as Perl itself.

=cut
