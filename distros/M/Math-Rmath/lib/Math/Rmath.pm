package Math::Rmath;
use v5.36;
use Exporter 'import';
use Scalar::Util qw(blessed looks_like_number);
use XSLoader;
use Math::Rmath::Registry;
use X::Rmath;
our $VERSION = '0.80';
our ($RNG, $DEFAULT_RNG);
sub CLONE {
    undef $DEFAULT_RNG;
    undef $RNG;
}
XSLoader::load(__PACKAGE__, $VERSION);
require MathVector;
require Math::Rmath::RNG;

sub _error ($message, $kind = 'InvalidArgument') {
    die bless { message => $message }, "X::Rmath::$kind";
}
sub NA () { undef }
sub NaN () { _constant(0) }
sub Inf () { _constant(1) }
sub true () { 1 }
sub false () { 0 }
sub _is_vector ($x) { blessed($x) && $x->isa('MathVector') }
sub _vector ($x) {
    return $x if _is_vector($x);
    return _from_array($x) if ref($x) eq 'ARRAY';
    _error('Unsupported input type') if ref($x);
    return _from_array([$x]);
}
sub mv (@items) {
    return _from_array([]) unless @items;
    # Import adjacent scalars together, not one allocation per number.
    my (@parts, @scalars);
    for my $item (@items) {
        if (ref($item)) {
            push @parts, _from_array([splice @scalars]) if @scalars;
            push @parts, _vector($item);
        } else { push @scalars, $item }
    }
    push @parts, _from_array(\@scalars) if @scalars;
    return $parts[0]->copy if @parts == 1 && _is_vector($items[0]);
    return $parts[0] if @parts == 1;
    return _concat(\@parts);
}
sub _options (@args) {
    _error('Expected named key/value arguments') if @args % 2;
    my %options;
    while (@args) {
        my ($key,$value) = splice @args,0,2;
        _error('Argument names must be strings') if !defined($key) || ref($key);
        _error("Duplicate argument '$key'") if exists $options{$key};
        $options{$key} = $value;
    }
    return %options;
}
sub _allowed ($options, @names) {
    my %allowed = map { $_ => 1 } @names;
    for my $name (keys %$options) { _error("Unknown argument '$name'") unless $allowed{$name} }
}
sub _count ($n) {
    _error('n must be a nonnegative finite integer') if !defined($n) || ref($n) ||
        !looks_like_number($n) || $n != $n || $n < 0 || $n > 9_007_199_254_740_991 || int($n) != $n;
    return $n;
}
sub _bool ($x, $name) {
    _error("$name must be true or false") if !defined($x) || ref($x) ||
        !looks_like_number($x) || ($x != 0 && $x != 1);
    return $x ? 1 : 0;
}
sub seq ($from, $to, @args) {
    my %o = _options(@args);
    _allowed(\%o,qw(length length_out by));
    _error('Choose only one of length, length_out, or by') if keys(%o) > 1;
    $from = _vector($from)->to_scalar; $to = _vector($to)->to_scalar;
    _error('seq requires finite endpoints') if !defined($from) || !defined($to) ||
        $from != $from || $to != $to || abs($from) == Inf || abs($to) == Inf;
    my $n;
    if (exists $o{by}) {
        my $by = _vector($o{by})->to_scalar;
        _error('Invalid seq step') if !defined($by) || !$by || $by != $by ||
            abs($by) == Inf || ($to > $from && $by < 0) || ($to < $from && $by > 0);
        my $span = $to-$from;
        my $steps = abs($span) == Inf ? $to/$by-$from/$by : $span/$by;
        $n = _count(int($steps + 1e-12)+1);
        my $last = $from+($n-1)*$by;
        if (abs($last) == Inf) {
            my $fraction = ($n-1)/$steps;
            $last = (1-$fraction)*$from+$fraction*$to;
        }
        $to = $last;
    } else { $n = _count($o{length} // $o{length_out} // (int(abs($to-$from))+1)) }
    return _sequence($from,$to,$n);
}
sub _default_rng () {
    return $DEFAULT_RNG //= Math::Rmath::RNG->new(seed => ((time ^ $$) & 0x7fff_ffff));
}
sub _resolve_rng ($explicit = undef) {
    return $explicit // $RNG // _default_rng();
}
sub _cross_length ($n,@parameters) {
    return $n if $n;
    # No outputs does not make inconsistent nonempty parameters valid.
    # Exclude observations: an empty observation vector can still have invalid
    # distribution parameters. Empty parameter vectors have no pairs to check.
    return 0 if grep { !$_->length } @parameters;
    for (@parameters) { $n = $_->length if $_->length > $n }
    for (@parameters) {
        _error('Parameter lengths must recycle exactly') if $n % $_->length;
    }
    return $n;
}

my @specs = Math::Rmath::Registry::specs();
my (%by_name, %variant);
for my $id (0 .. $#specs) {
    my $s = $specs[$id];
    if ($s->{variant}) { $variant{"$s->{name}:$s->{variant}"} = $id }
    else { $by_name{$s->{name}} = $id }
}
for my $id (0 .. $#specs) {
    $by_name{$specs[$id]{name}} //= $id;
}
sub _invoke ($id, @args) {
    my $s = $specs[$id];
    my ($input, $positional);
    # Odd argument count means a positional first argument, even means all named.
    if (@args % 2) { $input = shift @args; $positional = 1 }
    my %o = _options(@args);
    my $name = $s->{name};
    if ($s->{mode} eq 'r' && exists($o{ncp}) && $name =~ /\Ar(?:beta|f|t)\z/) {
        _error('n supplied twice') if $positional && exists $o{n};
        return _noncentral_random($name,$positional ? $input : delete($o{n}),%o);
    }
    if (exists $o{ncp}) {
        my %c = (chisq=>'nchisq', beta=>'nbeta', f=>'nf', t=>'nt');
        my $v = $c{$s->{family}};
        _error("ncp is not supported by $name") unless $v && exists $variant{"$name:$v"};
        $id = $variant{"$name:$v"}; $s = $specs[$id];
    }
    if ($s->{family} eq 'nbinom' && exists $o{mu}) {
        _error('Specify prob or mu, not both') if exists $o{prob};
        $id = $variant{"$name:nbinom_mu"}; $s = $specs[$id];
    }
    # Gamma's rate parameter is R's reciprocal scale alias.
    if ($s->{family} eq 'gamma' && exists $o{rate}) {
        _error('Specify rate or scale, not both') if exists $o{scale};
        my $rate = _vector(delete $o{rate});
        _validate($rate,'gamma','rate');
        $o{scale} = 1 / $rate;
    }
    my $count_name = $s->{family} =~ /\A(?:hyper|wilcox|signrank)\z/ ? 'nn' : 'n';
    _allowed(\%o,@{$s->{params}},qw(out rng), $s->{mode} eq 'r' ? $count_name : (),
        $s->{mode} eq 'd' ? 'log' : (),
        $s->{mode} =~ /^[pq]$/ ? qw(lower_tail log_p) : ());
    _error('rng is only valid for random generators') if exists $o{rng} && $s->{mode} ne 'r';
    my ($n, @vectors);
    if ($s->{mode} eq 'r') {
        _error("$count_name supplied twice") if $positional && exists $o{$count_name};
        $n = _count($positional ? $input : $o{$count_name});
    } else {
        my $first = $s->{params}[0];
        _error("$first supplied twice") if $positional && exists $o{$first};
        $o{$first} = $input if $positional;
    }
    for my $i (0 .. $#{$s->{params}}) {
        my $key = $s->{params}[$i];
        _error("Missing required argument '$key'") unless exists $o{$key} || defined $s->{defaults}[$i];
        my $v = _vector(exists $o{$key} ? $o{$key} : $s->{defaults}[$i]);
        # C exponential routines take scale, whereas R exposes rate.
        if ($s->{family} eq 'exp' && $key eq 'rate') {
            _validate($v,'exp','rate'); $v = 1 / $v;
        } elsif ($key eq 'expon_scaled') {
            # The C Bessel ABI uses 1/2 instead of FALSE/TRUE.
            _validate_boolean_vector($v); $v = $v + 1;
        } elsif ($i > 0 || $s->{mode} eq 'r') {
            _validate($v,$s->{family},$key);
        }
        push @vectors,$v;
    }
    if ($s->{mode} ne 'r') {
        $n = 0;
        my $empty = 0;
        for (@vectors) { $empty ||= !$_->length; $n = $_->length if $_->length > $n }
        $n = 0 if $empty;
    }
    for (@vectors) {
        _error('Vector lengths must divide output length exactly') if $n && (!$_->length || $n % $_->length);
    }
    # Cross-parameter validation is performed before mutation or RNG consumption.
    if ($s->{family} eq 'unif') {
        my $offset = $s->{mode} eq 'r' ? 0 : 1;
        _bounds($vectors[$offset],$vectors[$offset+1],
            _cross_length($n,@vectors[$offset..$#vectors]));
    }
    if ($s->{family} eq 'hyper') {
        my $offset = $s->{mode} eq 'r' ? 0 : 1;
        _hyper_bounds(@vectors[$offset .. $offset+2],
            _cross_length($n,@vectors[$offset..$#vectors]));
    }
    if ($s->{family} =~ /\A(?:wilcox|signrank)\z/) {
        my $offset = $s->{mode} eq 'r' ? 0 : 1;
        _rank_bounds($s->{family},$s->{mode} eq 'r',\@vectors,
            _cross_length($n,@vectors[$offset..$#vectors]));
    }
    my $lt = exists $o{lower_tail} ? _bool($o{lower_tail},'lower_tail') : 1;
    my $lp = $s->{mode} eq 'd' ?
        (exists $o{log} ? _bool($o{log},'log') : 0) :
        (exists $o{log_p} ? _bool($o{log_p},'log_p') : 0);
    _probabilities($vectors[0],$lp) if $s->{mode} eq 'q';
    my $out = $o{out};
    $out //= $vectors[0] if $s->{mode} ne 'r' && $vectors[0]->_is_inplace;
    return _apply($id,\@vectors,$n,$lt,$lp,$out,
        $s->{mode} eq 'r' ? _resolve_rng($o{rng}) : undef);
}
{
    no strict 'refs';
    for my $name (keys %by_name) {
        my $id = $by_name{$name};
        *{$name} = sub { _invoke($id,@_) };
        *{"MathVector::$name"} = sub { _invoke($id,@_) } unless $specs[$id]{mode} eq 'r';
    }
}
sub set_seed ($seed) { _resolve_rng()->set_seed($seed) }
sub _install_rng ($rng) {
    if (defined $RNG) { $RNG = $rng }
    else { $DEFAULT_RNG = $rng }
}
sub RNGkind (@args) {
    _error('RNGkind accepts uniform kind and normal kind; sampling is always Rejection') if @args > 2;
    my ($kind,$normal) = @args;
    my $current = _resolve_rng();
    # Validate the normal selection before a uniform-kind switch consumes state.
    my $normal_id = defined($normal) ? Math::Rmath::RNG::_normal_id($normal) : undef;
    _error('Create user-supplied normals on an RNG object with normal => coderef') if
        defined($normal_id) && $normal_id == 3;
    if (defined $kind) {
        _error('Switch away from callback normals on the object before changing uniform kind') if
            $current->normal_kind eq 'user-supplied';
        my $next = Math::Rmath::RNG->new(kind => $kind,
            normal_kind=>$normal // $current->normal_kind,seed=>1);
        _rng_switch(_resolve_rng(),$next);
        _install_rng($next);
    } elsif (defined $normal) {
        $current->normal_kind($normal);
    }
    return _resolve_rng()->kind;
}
sub Random_seed (@state) {
    if (@state) {
        my $state = @state == 1 && ref($state[0]) eq 'ARRAY' ? $state[0] : \@state;
        _install_rng(Math::Rmath::RNG->new(seed => $state));
    }
    my $state = _resolve_rng()->state;
    return wantarray ? @$state : $state;
}
sub _jump ($substream, @state) {
    my $state = @state == 1 && ref($state[0]) eq 'ARRAY' ? $state[0] : \@state;
    my $r = Math::Rmath::RNG->new(seed => $state);
    $substream ? $r->next_substream : $r->next_stream;
    my $next = $r->state;
    return wantarray ? @$next : $next;
}
sub nextRNGStream (@state) { _jump(0,@state) }
sub nextRNGSubStream (@state) { _jump(1,@state) }

sub _noncentral_random ($name,$n,@args) {
    $n = _count($n);
    my %o = _options(@args);
    my @parameters = $name eq 'rt' ? qw(df ncp) : $name eq 'rf' ? qw(df1 df2 ncp) : qw(shape1 shape2 ncp);
    _allowed(\%o,@parameters,qw(rng out));
    for my $key (@parameters) {
        _error("Missing required argument '$key'") unless exists $o{$key};
        $o{$key} = _vector($o{$key});
        _validate($o{$key},substr($name,1),$key);
        _error('Vector lengths must divide output length exactly') if $n && (!$o{$key}->length || $n % $o{$key}->length);
    }
    _check_output($o{out},$n) if defined $o{out};
    my $rng = _resolve_rng($o{rng});
    # A composite call must retain the same parameters across its internal
    # random calls AND arithmetic, not just snapshot one native kernel.
    if ($n && ($rng->kind eq 'user-supplied' || $rng->normal_kind eq 'user-supplied')) {
        $o{$_} = $o{$_}->copy for @parameters;
    }
    my $result;
    if ($name eq 'rt') {
        my $normal = rnorm($n,mean=>$o{ncp},rng=>$rng);
        $result = $normal / (rchisq($n,df=>$o{df},rng=>$rng)/$o{df})->sqrt;
    } elsif ($name eq 'rf') {
        my $a = rchisq($n,df=>$o{df1},ncp=>$o{ncp},rng=>$rng)/$o{df1};
        $result = $a / (rchisq($n,df=>$o{df2},rng=>$rng)/$o{df2});
    } else {
        my $a = rchisq($n,df=>2*$o{shape1},ncp=>$o{ncp},rng=>$rng);
        $result = $a / ($a + rchisq($n,df=>2*$o{shape2},rng=>$rng));
    }
    return defined($o{out}) ? _copy_into($result,$o{out}) : $result;
}
sub rmultinom ($n,@args) {
    $n = _count($n);
    my %o = _options(@args);
    _allowed(\%o,qw(size prob rng out));
    _error('rmultinom requires size and prob') unless exists($o{size}) && exists($o{prob});
    my $size = _vector($o{size})->to_scalar;
    _error('Multinomial size must be an integer between 0 and INT_MAX')
        unless defined($size) && looks_like_number($size) && $size >= 0 &&
            $size <= 2147483647 && int($size) == $size;
    return _multinom($n,$size,_vector($o{prob}),_resolve_rng($o{rng}),$o{out});
}
sub include_dir () {
    require File::Basename;
    require File::Spec;
    return File::Spec->catdir(File::Basename::dirname($INC{'Math/Rmath.pm'}),'Rmath');
}
# Free-function summaries match the corresponding methods.
{
    no strict 'refs';
    for my $name (qw(sum mean min max median var sd logspace_sum quantile quantiles IQR sort argsort order select)) {
        *{$name} = sub ($x,@args) { _vector($x)->$name(@args) };
    }
}
our @EXPORT = (grep(!/\A(?:abs|sqrt|exp|log)\z/, keys %by_name), qw(mv seq rmultinom NA NaN Inf true false set_seed RNGkind
    Random_seed nextRNGStream nextRNGSubStream sum mean min max median var sd logspace_sum
    quantile quantiles IQR argsort order select));
our @EXPORT_OK = (@EXPORT,qw(abs sqrt exp log));
our %EXPORT_TAGS = (all => \@EXPORT_OK);
1;

__END__

=head1 NAME

Math::Rmath - native vectorized Rmath bindings with R-compatible random streams

=head1 SYNOPSIS

 use v5.36;
 use Math::Rmath;
 set_seed(123);
 my $p = rnorm(100_000)->dnorm(log => true)->pnorm;
 say $p->mean->to_scalar;
 my $v = mv(1, undef, NaN, 4);
 say $v->is_na->sum->to_scalar; # 2

=head1 DESCRIPTION

See README.md and docs/API.md for supported functions, ownership, RNG
compatibility, native integration, and deliberate resolutions of the supplied
pseudocode examples. Numerical results always return MathVector, including in
list context. Use to_list for explicit conversion.

=head1 LICENSE

GPL-2-or-later. Vendored R sources retain their original notices.

=head1 AUTHOR

Dr Suman Khanal

=cut
