package PDL::ML::Gateway::Cascade;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.017';

sub new {
    my ($class, %args) = @_;
    croak 'tiers arrayref required' unless ref($args{tiers}) eq 'ARRAY' && @{ $args{tiers} };
    for my $tier (@{ $args{tiers} }) {
        my $name = ref($tier) eq 'HASH' ? ($tier->{name} // 'tier') : 'tier';
        croak "Tier '$name' missing call coderef"
            unless ref($tier) eq 'HASH' && ref($tier->{call}) eq 'CODE';
    }
    return bless {
        tiers => $args{tiers},
    }, $class;
}

sub execute {
    my ($self, $request) = @_;
    my @errors;
    for my $tier (@{ $self->{tiers} }) {
        my $name = $tier->{name} // 'tier';
        my $fn   = $tier->{call};
        my ($res, $err);
        {
            local $@;
            $res = eval { $fn->($request) };
            $err = $@;
        }
        if (!$err && defined $res) {
            return ($res, $name);
        }
        push @errors, "$name: " . ($err || 'undef');
    }
    croak 'All cascade tiers failed: ' . join('; ', @errors);
}

1;

__END__

=head1 NAME

PDL::ML::Gateway::Cascade - Try a list of backends in order until one succeeds

=head1 DESCRIPTION

A cascade holds a list of tiers, such as a local model and then a cloud model.
Each tier is a code reference. A request goes to the next tier when one fails.

=head1 METHODS

=head2 new

=for ref

Create a cascade from a list of tiers.

=for usage

    my $cascade = PDL::ML::Gateway::Cascade->new(tiers => [
      { name => 'local', call => sub { my ($request) = @_; ... } },
      { name => 'cloud', call => sub { my ($request) = @_; ... } },
    ]);

C<name> is C<tier> by default. Dies if C<tiers> is not an array reference with
at least one entry, or if an entry has no C<call> code reference.

=head2 execute

=for ref

Pass a request to each tier in order and return the first result.

=for usage

    my ($result, $name) = $cascade->execute($request);

C<$request> can be any value; the tiers get it unchanged. A tier fails if it
dies or returns C<undef>. Each one is called in scalar context. Returns the
result and the name of the tier that gave it, so call this in list context.
Dies with all the errors if every tier fails.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
