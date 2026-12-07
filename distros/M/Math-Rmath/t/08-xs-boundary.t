use v5.36;
use Test::More;
use Math::Rmath;
use File::Temp qw(tempdir);
use File::Spec;

{
    package BoundaryArray;
    sub TIEARRAY ($class,$values) { bless {values=>$values,fetches=>0},$class }
    sub FETCHSIZE ($self) { scalar @{$self->{values}} }
    sub FETCH ($self,$index) { $self->{fetches}++; $self->{values}[$index] }
}
{
    package BoundaryScalar;
    sub TIESCALAR ($class,$value,$throws=0) { bless {value=>$value,throws=>$throws,fetches=>0},$class }
    sub FETCH ($self) {
        $self->{fetches}++;
        die "FETCH sentinel\n" if $self->{throws};
        return $self->{value};
    }
}
tie my @tied,'BoundaryArray',[10,11,undef,NaN];
my $v = mv(\@tied);
is_deeply($v->slice(0,1,2)->to_arrayref,[10,11,undef],'tied array FETCH imports numeric/NA values');
ok($v->at(3) != $v->at(3),'tied array preserves NaN separately');
is((tied @tied)->{fetches},4,'one FETCH per imported tied-array element');
my @elements;
my $element = tie $elements[0],'BoundaryScalar',42;
is(mv(\@elements)->to_scalar,42,'unfetched tied scalar element imports its number');
is($element->{fetches},1,'tied scalar element fetched exactly once');
my @throwing;
tie $throwing[0],'BoundaryScalar',0,1;
my $ok = eval { mv(\@throwing); 1 };
ok(!$ok,'throwing FETCH is propagated');
like("$@",qr/FETCH sentinel/,'FETCH exception text retained');
my @invalid;
tie $invalid[0],'BoundaryScalar','not numeric';
$ok = eval { mv(\@invalid); 1 };
ok(!$ok && ref($@) eq 'X::Rmath::InvalidArgument','invalid FETCH value rejected, not NA');

# These must survive as real Perl exceptions. Executing each in a subprocess
# distinguishes exception handling from a segfault/nonzero crash exit.
my $program_dir=tempdir(CLEANUP=>1);
my $program_number=0;
for my $code (
    'Math::Rmath::_concat(undef)',
    'Math::Rmath::_concat({})',
    'my @a; $#a=0; Math::Rmath::_concat(\@a)',
    'Math::Rmath::_rank_bounds("wilcox",1,[],1)',
    'Math::Rmath::_rank_bounds("signrank",1,[mv([])],1)',
    'Math::Rmath::_rank_bounds("bogus",1,[mv(1)],1)',
    'Math::Rmath::_apply(0,undef,1,1,0,undef,undef)',
    'Math::Rmath::_apply(0,[mv(1)],1,1,0,undef,undef)',
    'Math::Rmath::_apply(-1,[mv(1)],1,1,0,undef,undef)',
    'my @a; $#a=2; Math::Rmath::_apply(0,\@a,1,1,0,undef,undef)',
    'Math::Rmath::_bounds(mv([]),mv(1),1)',
    'Math::Rmath::_hyper_bounds(mv([]),mv(1),mv(1),1)',
    'my @s=Math::Rmath::Registry::specs(); my ($i)=grep {$s[$_]{name} eq "rnorm"} 0..$#s; Math::Rmath::_apply($i,[mv(0),mv(1)],1,1,0,undef,undef)',
) {
    my $script = 'use Math::Rmath; my $ok=eval { '.$code.'; 1 }; '.
        'exit(!$ok && ref($@) eq "X::Rmath::InvalidArgument" ? 0 : 91);';
    # Win32 still reconstructs a command line for system LIST. A Perl source
    # file avoids nested quote/metacharacter interpretation of an -e program.
    my $path=File::Spec->catfile($program_dir,'boundary script '.++$program_number.'.pl');
    open my $fh,'>:raw',$path or die "$path: $!";
    print {$fh} $script,"\n" or die "$path: $!";
    close $fh or die "$path: $!";
    my $status=system($^X,'-Mblib',$path);
    is($status,0,"malformed XS input safely throws: $code");
}
is_deeply(mv(1,2,[3,4])->to_arrayref,[1,2,3,4],'ordinary concatenation unchanged');
is(pnorm(0)->to_scalar,.5,'ordinary generated dispatch unchanged');
my $rng = Math::Rmath::RNG->new(kind=>'Wichmann-Hill',seed=>1);
my @state = @{$rng->state};
my $saved = [@state];
tie my @tied_state,'BoundaryArray',\@state;
$rng->state(\@tied_state);
is_deeply($rng->state,$saved,'tied RNG state restored through a stable snapshot');
is((tied @tied_state)->{fetches},scalar(@state),'state fetched once per word');
{
    package GrowingState;
    sub TIEARRAY ($class,$values) { bless {values=>$values,fetches=>0},$class }
    sub FETCHSIZE ($self) { scalar @{$self->{values}} }
    sub FETCH ($self,$index) {
        push @{$self->{values}},(1)x800 if $index == 0;
        $self->{fetches}++;
        return $self->{values}[$index];
    }
}
my @growing_values = @$saved;
tie my @growing,'GrowingState',\@growing_values;
$rng->state(\@growing);
is_deeply($rng->state,$saved,'state snapshot keeps its initial length if FETCH grows source');
is((tied @growing)->{fetches},scalar(@$saved),'grown source does not extend native state loop');
{
    package MovingVectors;
    sub TIEARRAY ($class) { bless [Math::Rmath::mv(1),Math::Rmath::mv(2)],$class }
    sub FETCHSIZE ($self) { 2 }
    sub FETCH ($self,$index) { $self->[0]=undef if $index == 1; $self->[$index] }
}
tie my @moving,'MovingVectors';
is_deeply(Math::Rmath::_concat(\@moving)->to_arrayref,[1,2],
    'snapshot retains earlier native objects when later FETCH releases them');
done_testing;
