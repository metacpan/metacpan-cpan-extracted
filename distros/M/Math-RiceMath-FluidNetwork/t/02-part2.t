package main;
use strict;
use warnings;
use Test2::V0;
use FindBin                      ();
use Carp                         qw(croak);
use Math::RiceMath::FluidNetwork ();

sub require_references {
    plan skip_all => 'repository checkout required'
        if !-e "$FindBin::Bin/../../.git" && !$ENV{RICEMATH_FLUID_NETWORK_RESULTS};
    return;
}
require_references();
#<<<
my @names = qw(emitter_flow pressure_demand reynolds darcy_friction_factor darcy_weisbach_loss
    colebrook_friction_factor churchill_friction_factor haaland_friction_factor
    hazen_williams_resistance hazen_williams_loss work_len check_slices ldlt_solve
    gga_solve inp_counts inp_read flow_unit_factor);
sub numbers { my ($bits)=@_;return [] if $bits eq '-'; return [map {unpack 'd>', pack 'H*', $_} split /,/msx, $bits]; }
sub take_list { my ($a)=@_; return [splice @{$a},0,shift @{$a}]; }
sub records {
    my ($a,$fields)=@_; my @items;
    for (1..shift @{$a}) {my %item; @item{@{$fields}}=splice @{$a},0,@{$fields}; push @items,\%item;}
    return \@items;
}
sub run_case {
    my ($id,$a,$function,$expected)=@_;
    return $function->(@{$a}) if $id<11 || $id==16;
    if ($id==12) {my $matrix=take_list($a); $function->($matrix,$a); return [@{$matrix},@{$a}];}
    if ($id==14) {my $v=$function->(pack 'C*',@{$a}); return [@{$v}{qw(junctions reservoirs tanks pipes)}];}
    if ($id==15) {
        my $text=pack 'C*',@{take_list($a)}; my %tables;
        my @fields=([qw(elevation demand)],[qw(head)],[qw(elevation init_level min_level max_level diameter)],
            [qw(start end length diameter roughness minor_loss open)]);
        my @groups=qw(junction reservoir tank pipe); my @plural=qw(junctions reservoirs tanks pipes);
        for my $i (0..3) {$tables{$groups[$i].'_ids'}=[map {{}} 1..$a->[$i]]; $tables{$plural[$i]}=[map {{}} 1..$a->[$i]];}
        my $options=$function->($text,\%tables); my @result; my @want=@{$expected};
        for my $i (0..3) {
            for my $idtext (@{$tables{$groups[$i].'_ids'}}) {my($offset,$len)=splice @want,0,2; is($idtext,substr($text,$offset,$len),'ID copied');push @result,$offset,$len;}
            for my $item (@{$tables{$plural[$i]}}) {push @result,@{$item}{@{$fields[$i]}}; splice @want,0,@{$fields[$i]};}
        }
        return [@result,@{$options}{qw(units headloss)}];
    }
    my $net={junctions=>records($a,[qw(elevation demand)]),fixed=>records($a,[qw(head)]),
        pipes=>records($a,[qw(start end length diameter roughness minor_loss open)])};
    my @extra;
    if ($id==13) {
        shift @{$a}; my $options={tolerance=>shift @{$a},max_iterations=>shift @{$a}};
        my $loss=sub {my($k,$q)=@_;my $p=$net->{pipes}->[$k];my $single=$function != Math::RiceMath::FluidNetwork->can('gga_solve');
            my $major=Math::RiceMath::FluidNetwork->can('hazen_williams_loss'.($single?'_f32':q{}))->($q,@{$p}{qw(length diameter roughness)});
            if ($p->{minor_loss}) {my $type=$single?'float':'double';my $minor=[0,0];my $detail=Math::RiceMath::FluidNetwork::FFI::record_class('Detail')->new;
                Math::RiceMath::FluidNetwork::FFI::loader()->function('rm_fluidnetwork_minor_loss'.($single?'_f32':q{}),[$type,$type,$type,"$type\[2\]",'record(Math::RiceMath::FluidNetwork::FFI::Detail)*'],'sint32')->call($q,$p->{diameter},$p->{minor_loss},$minor,$detail);
                $major=[$major->[0]+$minor->[0],$major->[1]+$minor->[1]]; $major=[unpack 'f*',pack 'f*',@{$major}] if $single;}
            return $major;};
        @extra=($loss,$options);
    }
    my ($work,$heads,$flows)=(take_list($a),take_list($a),$a);
    my $stats=$function->($net,@extra,$work,$heads,$flows);
    return $id==11 ? [] : [@{$heads},@{$flows},@{$stats}{qw(iterations change)}];
}
# Given an absent override, when loaded, then both library locations are named.
{local $ENV{RICEMATH_FLUID_NETWORK_LIB}='/nonexistent/ricemath-fluid-network';
my $error=dies {Math::RiceMath::FluidNetwork->can('reynolds')->(1,1,1);};
isa_ok($error,'Math::RiceMath::FluidNetwork::Error::LibraryNotFound');like("$error",qr/RICEMATH_FLUID_NETWORK_LIB=.*fallback=/msx,'both locations');}
# Given native Rust outputs, when Perl calls both precisions, then their bits agree.
# The gate writes these bits with one run of the Rust fixture_results example.
my $path=$ENV{RICEMATH_FLUID_NETWORK_RESULTS};
open my $ref,'<',$path or croak "Rust reference results: $!";
my @rows=<$ref>;close $ref or croak "Rust reference results: $!";
my (%seen,%errors);
for my $line (@rows) {
    chomp $line; my($tag,$ty,$id,$case,$input,$output,$status,$field)=split /\t/msx,$line;
    next if $tag ne 'R' || $id>16;
    my $name=$names[$id].($ty eq 'f32' ? '_f32':q{}); my $function=Math::RiceMath::FluidNetwork->can($name);
    ok($function,"$name exists") or next;
    my $key="$name:$input"; next if $seen{$key}++;
    my $expected=numbers($output); my $got; my $ok=eval {$got=run_case($id,numbers($input),$function,$expected);1;}; my $error=$@;
    if ($status) {my @kinds=qw(OK InvalidInput Singular NoConvergence NoValue Parse NullPointer Panic UnknownError);isa_ok($error,'Math::RiceMath::FluidNetwork::Error::'.$kinds[$status & 255]);is($error->status,$status,"$name status");is($error->field,$field eq '-' ? q{}:$field,"$name field");$errors{$id}=1;}
    else {ok($ok,"$name returns") or diag("$error"); $got=[$got] if ref $got ne 'ARRAY';is(pack($ty eq 'f32'?'f*':'d*',@{$got}),pack($ty eq 'f32'?'f*':'d*',@{$expected}),"$name Rust bits");}
}
# Given POD, when exports are inspected, then every public name is documented.
open my $pod,'<',"$FindBin::Bin/../lib/Math/RiceMath/FluidNetwork.pm" or croak "POD: $!";
my $text=do {local $/ = undef;<$pod>}; close $pod or croak "POD: $!";
is(scalar @Math::RiceMath::FluidNetwork::EXPORT_OK,68,'68 exports');
for my $name (@Math::RiceMath::FluidNetwork::EXPORT_OK) {like($text,qr/\b\Q$name\E\b/msx,"$name POD");}
# Given a callback exception, when C returns, then the identical object is rethrown.
for my $suffix (q{},'_f32') {
    my $net={junctions=>[{elevation=>0,demand=>1}],fixed=>[{head=>4}],pipes=>[{start=>1,end=>0,length=>1,diameter=>1,roughness=>1,minor_loss=>0,open=>1}]};
    my $sentinel=bless {},'Local::Failure';my $call=Math::RiceMath::FluidNetwork->can("gga_solve$suffix");
    my $error=dies {$call->($net,sub {croak $sentinel},{tolerance=>0.001,max_iterations=>100},[(0)x4],[0],[0]);};
    is($error,$sentinel,'callback exception identity');
    like(dies {$call->($net,sub {[1,2,3]},{tolerance=>0.001,max_iterations=>100},[(0)x4],[0],[0]);},qr/loss[ ]must[ ]return[ ]two[ ]values/msx,'callback length guarded');
    $error=dies {Math::RiceMath::FluidNetwork->can("ldlt_solve$suffix")->([0],[1]);};
    isa_ok($error,'Math::RiceMath::FluidNetwork::Error::Singular');is($error->index,0,'junction index');ok(!defined $error->expected,'unset numeric field');
}
# Second valid buffer/count cases, recorded by a native Rust core probe in this row.
sub buffer_cases {
for my $suffix (q{},'_f32') {
    for my $entry ([1,4],[2,8]) {is(Math::RiceMath::FluidNetwork->can("work_len$suffix")->($entry->[0],1),$entry->[1],'work length');}
    for my $entry ([2,4],[4,2]) {my $a=[$entry->[0]];my $b=[8];Math::RiceMath::FluidNetwork->can("ldlt_solve$suffix")->($a,$b);is(pack('f*',@{$a},@{$b}),pack('f*',$entry->[0],$entry->[1]),'LDLT core bits');}
    for my $n (1,2) {ok(!defined Math::RiceMath::FluidNetwork->can("check_slices$suffix")->({fixed=>[{head=>4}]},[(0)x$n],[],[]),'slice validation');}
}
return;
}
buffer_cases();
my $detail_error=dies {Math::RiceMath::FluidNetwork->can('reynolds')->(1,0,1);};
is($detail_error->reason,'must be finite and greater than 0','C reason');is($detail_error->kind_name,'invalid_input','kind name');is($detail_error->position,1,'argument position');
my $slice_error=dies {Math::RiceMath::FluidNetwork->can('check_slices')->({junctions=>[{elevation=>0,demand=>1}],fixed=>[{head=>4}],pipes=>[]},[],[0],[]);};
isa_ok($slice_error,'Math::RiceMath::FluidNetwork::Error::InvalidInput');is($slice_error->field,'work','model error field');ok(!defined $slice_error->expected,'unset expected size');ok(!defined $slice_error->found,'unset found size');
my $all=Math::RiceMath::FluidNetwork::FFI::record_class('Detail')->new(set=>31,expected=>2,found=>1,index=>3,expected_value=>4,found_value=>5);
my $marked=dies {Math::RiceMath::FluidNetwork::Error->throw(1,$all);};is([map {$marked->$_} qw(expected found index expected_value found_value)],[2,1,3,4,5],'all marked numeric fields');
like(dies {Math::RiceMath::FluidNetwork->can('reynolds')->(1);},qr/Wrong[ ]argument[ ]count/msx,'arity checked before FFI');
#>>>
done_testing;
1;
