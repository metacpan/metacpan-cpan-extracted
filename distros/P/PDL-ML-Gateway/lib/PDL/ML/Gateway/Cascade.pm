package PDL::ML::Gateway::Cascade;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.016';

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
