package Math::Rmath::RNG;
use v5.36;
use Scalar::Util qw(looks_like_number);
my @names = ('Wichmann-Hill','Marsaglia-Multicarry','Super-Duper',
    'Mersenne-Twister','Knuth-TAOCP','user-supplied','Knuth-TAOCP-2002',"L'Ecuyer-CMRG");
my %kinds = map { lc($names[$_]) => $_ } 0..$#names;
my @normal_names = ('Buggy Kinderman-Ramage','Ahrens-Dieter','Box-Muller',
    'user-supplied','Inversion','Kinderman-Ramage');
my %normals = map { lc($normal_names[$_]) => $_ } 0..$#normal_names;
sub _normal_id ($name) {
    Math::Rmath::_error('Unknown normal kind') if !defined($name) || ref($name) ||
        !exists $normals{lc $name};
    return $normals{lc $name};
}
sub CLONE_SKIP { 1 }
sub new ($class,@args) {
    my %o = Math::Rmath::_options(@args);
    Math::Rmath::_allowed(\%o,qw(kind seed uniform init normal_kind normal));
    my $kind = $o{kind};
    if (ref($o{seed}) eq 'ARRAY') {
        my $code = $o{seed}[0];
        Math::Rmath::_error('Invalid state kind') if !defined($code) || ref($code) ||
            !looks_like_number($code) || $code < 10000 || $code > 10507 ||
            int($code) != $code || $code % 100 > 7 || int(($code%10000)/100) == 3;
        $kind //= $names[$code%100];
        my $normal = $normal_names[int(($code%10000)/100)];
        Math::Rmath::_error('State normal kind conflicts with normal_kind') if
            exists($o{normal_kind}) && _normal_id($o{normal_kind}) != _normal_id($normal);
        $o{normal_kind} = $normal;
    }
    $kind //= 'Mersenne-Twister';
    Math::Rmath::_error('Unknown RNG kind') if ref($kind) || !exists $kinds{lc $kind};
    my $id = $kinds{lc $kind};
    if ($id == 5) {
        Math::Rmath::_error('user-supplied requires uniform => coderef') unless ref($o{uniform}) eq 'CODE';
        Math::Rmath::_error('init must be a coderef') if exists($o{init}) && ref($o{init}) ne 'CODE';
    } else {
        Math::Rmath::_error('Callbacks are only valid for user-supplied RNG') if exists($o{uniform}) || exists($o{init});
    }
    my $normal = _normal_id($o{normal_kind} // 'Inversion');
    Math::Rmath::_error('user-supplied normal kind requires normal => coderef') if
        $normal == 3 && ref($o{normal}) ne 'CODE';
    Math::Rmath::_error('normal callback requires normal_kind => user-supplied') if
        $normal != 3 && exists($o{normal});
    my $self = Math::Rmath::_rng_new($id,$o{uniform},$o{init});
    Math::Rmath::_rng_normal($self,$normal,$o{normal});
    if (ref($o{seed}) eq 'ARRAY') { Math::Rmath::_rng_restore($self,$o{seed}) }
    else { $self->set_seed($o{seed} // ((time ^ $$) & 0x7fff_ffff)) }
    return $self;
}
sub kind ($self) { $names[Math::Rmath::_rng_kind($self)] }
sub normal_kind ($self,@args) {
    if (@args) {
        my $id = _normal_id(shift @args);
        my %o = Math::Rmath::_options(@args);
        Math::Rmath::_allowed(\%o,'normal');
        Math::Rmath::_error('normal callback requires user-supplied normal kind') if
            $id != 3 && exists($o{normal});
        Math::Rmath::_rng_normal($self,$id,$o{normal});
    }
    return $normal_names[Math::Rmath::_rng_normal_kind($self)];
}
sub set_seed ($self,$seed) {
    Math::Rmath::_error('Seed must be a signed 32-bit integer') if !defined($seed) || ref($seed) ||
        !looks_like_number($seed) || $seed <= -2147483648 || $seed > 2147483647 || int($seed) != $seed;
    Math::Rmath::_rng_seed($self,$seed);
    return $self;
}
sub state ($self,@state) {
    if (@state) {
        Math::Rmath::_error('state expects one array reference') unless @state == 1;
        Math::Rmath::_rng_restore($self,$state[0]);
    }
    return Math::Rmath::_rng_state($self);
}
sub copy ($self) {
    my $checkpoint = $self->checkpoint;
    return __PACKAGE__->new(seed => $checkpoint->{state})->checkpoint($checkpoint);
}
sub checkpoint ($self,@args) {
    if (@args) {
        Math::Rmath::_error('checkpoint expects one checkpoint hash reference') unless
            @args == 1 && ref($args[0]) eq 'HASH';
        my $c = $args[0];
        Math::Rmath::_error('Invalid checkpoint') unless
            keys(%$c) == 3 && defined($c->{version}) && !ref($c->{version}) &&
            "$c->{version}" eq '1' && ref($c->{state}) eq 'ARRAY' &&
            defined($c->{box_muller}) && !ref($c->{box_muller}) &&
            looks_like_number($c->{box_muller}) && abs($c->{box_muller}) < Math::Rmath::Inf();
        # Validate using a separate object before touching the destination.
        my $candidate = __PACKAGE__->new(seed=>$c->{state});
        Math::Rmath::_error('Checkpoint uniform kind differs from RNG') unless
            $candidate->kind eq $self->kind;
        Math::Rmath::_rng_cache($candidate,$c->{box_muller});
        $self->state($c->{state});
        Math::Rmath::_rng_cache($self,$c->{box_muller});
        return $self;
    }
    return {version=>1,state=>$self->state,
        box_muller=>Math::Rmath::_rng_cache($self)};
}
sub supports ($self,$capability) {
    return $self->kind eq "L'Ecuyer-CMRG" ? 1 : 0 if $capability eq 'streams' || $capability eq 'substreams';
    return $self->kind ne 'user-supplied' && $self->normal_kind ne 'user-supplied' ? 1 : 0
        if $capability eq 'state' || $capability eq 'checkpoint';
    return 0;
}
sub next_stream ($self) { Math::Rmath::_rng_jump($self,0); $self }
sub next_substream ($self) { Math::Rmath::_rng_jump($self,1); $self }
require Math::Rmath unless $Math::Rmath::VERSION;
1;

__END__

=head1 NAME

Math::Rmath::RNG - Reproducible R-compatible random generator objects

=head1 AUTHOR

Dr Suman Khanal

=head1 LICENSE

GPL-2-or-later. Upstream R kernel notices are preserved.

=cut
