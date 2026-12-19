package PETSGI::Form;
use strict;
use warnings;
use Exporter 'import';
our @EXPORT_OK=qw(form field submit cancel);
our $current;
sub form (&) {
    my ($build)=@_; my $f={fields=>[]}; local $current=$f; $build->();
    die "form needs submit and cancel\n" unless $f->{submit} && $f->{cancel};
    die "too many fields\n" if @{$f->{fields}}>3;
    my %used=map {$_=>1} keys %{$f->{submit}{hidden}};
    my $max=0; $max+=length($_)+1+length($f->{submit}{hidden}{$_})+1 for keys %used;
    for my $field (@{$f->{fields}}) {
        die "duplicate hidden key\n" if $used{$field->{name}}++;
        $max+=length($field->{name})+2+$field->{maxlength};
    }
    die "form exceeds 254-byte transport budget\n" if $max>254;
    $f
}
sub field {
    my ($name,%o)=@_; die "field outside form\n" unless $current;
    die "bad field name\n" unless $name =~ /\A[a-z][a-z0-9_]{0,11}\z/;
    die "duplicate field\n" if grep {$_->{name} eq $name} @{$current->{fields}};
    my $max=$o{maxlength}//22; my $value=$o{value}//'';
    die "bad field length\n" unless $max =~ /\A\d+\z/ && $max>=1 && $max<=24 && length($value)<=$max;
    die "bad value\n" unless $value =~ /\A[A-Z0-9 .'-]*\z/;
    die "bad label\n" unless ($o{label}//'') =~ /\A[A-Z0-9 ]{1,24}\z/;
    push @{$current->{fields}}, {name=>$name,label=>$o{label},value=>$value,maxlength=>$max,required=>$o{required}?1:0};
}
sub submit {
    my ($label,%o)=@_; die "submit outside form\n" unless $current && !$current->{submit};
    die "bad action\n" unless ($o{action}//'') =~ /\A[a-z0-9_-]{1,31}\z/;
    die "bad submit label\n" unless $label =~ /\A[A-Z0-9 ?!]{1,50}\z/;
    my $hidden=$o{hidden}//{}; die "bad hidden data\n" unless ref($hidden) eq 'HASH';
    for my $k (keys %$hidden) {
        die "bad hidden value\n" unless $k =~ /\A[a-z][a-z0-9_]{0,11}\z/ && $hidden->{$k} =~ /\A[a-zA-Z0-9_-]{1,32}\z/;
        die "duplicate hidden key\n" if grep {$_->{name} eq $k} @{$current->{fields}};
    }
    $current->{submit}={label=>$label,action=>$o{action},hidden=>{%$hidden}};
}
sub cancel {
    my ($label,%o)=@_; die "cancel outside form\n" unless $current && !$current->{cancel};
    die "bad cancel page\n" unless ($o{page}//'') =~ /\A[a-z0-9_-]{1,31}\z/;
    $current->{cancel}={label=>$label,page=>$o{page}};
}
1;
