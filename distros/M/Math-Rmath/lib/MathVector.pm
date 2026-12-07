package MathVector;
use v5.36;
use overload
    '+' => sub { _binary(@_,'+') },
    '-' => sub { _binary(@_,'-') },
    '*' => sub { _binary(@_,'*') },
    '/' => sub { _binary(@_,'/') },
    '**' => sub { _binary(@_,'**') },
    '%' => sub { _binary(@_,'%') },
    '>' => sub { _binary(@_,'>') },
    '>=' => sub { _binary(@_,'>=') },
    '<' => sub { _binary(@_,'<') },
    '<=' => sub { _binary(@_,'<=') },
    '==' => sub { _binary(@_,'==') },
    '!=' => sub { _binary(@_,'!=') },
    '&' => sub { _binary(@_[0..2],'&') },
    '|' => sub { _binary(@_[0..2],'|') },
    'neg' => sub { Math::Rmath::_binary(Math::Rmath::mv(0),$_[0],'-') },
    'abs' => sub { $_[0]->abs },
    'sqrt' => sub { $_[0]->sqrt },
    'exp' => sub { $_[0]->exp },
    'log' => sub { $_[0]->log },
    'bool' => sub { Math::Rmath::_error('Vector truth is ambiguous; use to_scalar or an explicit reduction') },
    '0+' => sub { $_[0]->to_scalar // Math::Rmath::NaN() },
    '""' => sub { $_[0]->_stringify },
    '.' => sub {
        my ($a,$b,$swap) = @_;
        my $text = $a->_stringify;
        my $other = "$b";
        return $swap ? $other.$text : $text.$other;
    },
    'fallback' => 0;

sub CLONE_SKIP { 1 }
sub from ($class,@items) { Math::Rmath::mv(@items) }
sub zeros ($class,$n) { Math::Rmath::_allocate(Math::Rmath::_count($n)) }
sub _binary ($a,$b,$swap,$op) {
    ($a,$b) = ($b,$a) if $swap;
    Math::Rmath::_binary(Math::Rmath::_vector($a),Math::Rmath::_vector($b),$op);
}
sub to_list ($self) { @{$self->to_arrayref} }
sub as_native ($self) { $self->_native }
sub is_na ($self) { $self->_missing(0) }
sub is_nan ($self) { $self->_missing(1) }
sub _stringify ($self) {
    my $limit = $self->length < 12 ? $self->length : 12;
    my @s = map {
        my $x = $self->at($_);
        !defined($x) ? 'NA' : $x != $x ? 'NaN' : "$x";
    } 0 .. $limit-1;
    push @s,'...' if $self->length > $limit;
    return 'MathVector(' . join(', ',@s) . ')';
}
sub slice ($self,@indices) {
    if (@indices == 1 && !ref($indices[0]) && defined($indices[0]) && $indices[0] =~ /:/) {
        Math::Rmath::_error('Use slice("start:end[:step]")') unless
            $indices[0] =~ /\A(-?\d+):(-?\d+)(?::(-?\d+))?\z/;
        my ($start,$end,$step) = ($1,$2,$3);
        if (!defined $step) {
            my $a = $start < 0 ? $start+$self->length : $start;
            my $b = $end < 0 ? $end+$self->length : $end;
            $step = $a <= $b ? 1 : -1;
        }
        # A stride longer than the entire buffer can select at most one value.
        # Normalize before XS IV coercion (large UV strings otherwise wrap).
        $step = ($step < 0 ? -1 : 1)*($self->length+1)
            if abs($step) > $self->length+1;
        return $self->_slice_range($start,$end,$step);
    }
    my $positions = @indices == 1 && ref($indices[0]) ?
        Math::Rmath::_vector($indices[0]) : Math::Rmath::mv(@indices);
    return $self->_slice_indices($positions);
}
sub set ($self,@args) {
    my %o = Math::Rmath::_options(@args);
    Math::Rmath::_allowed(\%o,qw(indices values));
    Math::Rmath::_error('set requires indices and values') unless exists $o{indices} && exists $o{values};
    return $self->_set(Math::Rmath::_vector($o{indices}),Math::Rmath::_vector($o{values}));
}
sub where ($self,$condition) { $self->_where(Math::Rmath::_vector($condition)) }
sub select ($self,$callback) {
    Math::Rmath::_error('select requires a coderef') unless ref($callback) eq 'CODE';
    my @indices;
    for my $i (0 .. $self->length-1) { push @indices,$i if $callback->($self->at($i),$i) }
    return $self->slice(\@indices);
}
sub select_map ($self,$callback) {
    Math::Rmath::_error('select_map requires a coderef') unless ref($callback) eq 'CODE';
    return Math::Rmath::mv(map { $callback->($self->at($_),$_) } 0 .. $self->length-1);
}
{
    no strict 'refs';
    for my $name (qw(sum mean min max median var sd logspace_sum)) {
        *{$name} = sub ($self,@args) {
            my %o = Math::Rmath::_options(@args);
            Math::Rmath::_allowed(\%o,'na_rm');
            return $self->_summary($name, exists($o{na_rm}) ? Math::Rmath::_bool($o{na_rm},'na_rm') : 0);
        };
    }
}
sub quantile ($self,@args) {
    my $p;
    $p = shift @args if @args % 2;
    my %o = Math::Rmath::_options(@args);
    Math::Rmath::_allowed(\%o,qw(probs na_rm type));
    Math::Rmath::_error('type must be a numeric scalar')
        if exists($o{type}) && (!defined($o{type}) || ref($o{type}) ||
            !Scalar::Util::looks_like_number($o{type}));
    Math::Rmath::_error('probs supplied twice') if defined($p) && exists $o{probs};
    Math::Rmath::_error('Only R quantile type 7 is currently supported','Unsupported')
        if exists($o{type}) && $o{type} != 7;
    $p = $o{probs} // $p // [0,.25,.5,.75,1];
    return $self->_quantile(Math::Rmath::_vector($p),
        exists($o{na_rm}) ? Math::Rmath::_bool($o{na_rm},'na_rm') : 0);
}
sub quantiles ($self,@args) { $self->quantile(@args) }
sub IQR ($self,@args) {
    my $q = $self->quantile(probs => [.25,.75],@args);
    return $q->slice(1)-$q->slice(0);
}
sub _sorting ($self,$indices,$base,@args) {
    my %o = Math::Rmath::_options(@args);
    Math::Rmath::_allowed(\%o,qw(na_last decreasing na_rm));
    my $last = exists($o{na_last}) && defined($o{na_last}) ?
        Math::Rmath::_bool($o{na_last},'na_last') : -1;
    $last = -1 if exists($o{na_rm}) && Math::Rmath::_bool($o{na_rm},'na_rm');
    return $self->_order($last, exists($o{decreasing}) ?
        Math::Rmath::_bool($o{decreasing},'decreasing') : 0,$indices,$base);
}
sub sort ($self,@args) { $self->_sorting(0,0,@args) }
sub argsort ($self,@args) { $self->_sorting(1,0,@args) }
sub order ($self,@args) { $self->_sorting(1,0,@args) }
require Math::Rmath unless $Math::Rmath::VERSION;
1;

__END__

=head1 NAME

MathVector - Native numeric vectors for Math::Rmath

=head1 AUTHOR

Dr Suman Khanal

=head1 LICENSE

GPL-2-or-later.

=cut
