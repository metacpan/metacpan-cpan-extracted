#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use App::FargateStack::Builder::HTTPService;
use App::FargateStack::Builder::Utils;
use App::Route53;
use English qw(-no_match_vars);
use Test::More;

my $domain = 'www.example.com';
my $alb    = 'web-alb-1.us-east-1.elb.amazonaws.com';

{
  package Local::Route53;

  our @ISA = ('App::Route53');

  sub new                       { my ( $class, @records ) = @_; return bless { records => \@records }, $class; }
  sub list_resource_record_sets { return $_[0]->{records}; }
  sub check_result              { return 1; }
}

{
  package Local::Stack;

  sub new {
    my ( $class, %args ) = @_;

    return bless {
      dryrun => q{},
      config => { domain => $domain, route53 => { zone_id => 'Z1' }, alb => { type => 'public', %{ $args{alb} // {} } } },
      %args{ grep { exists $args{$_} } qw(records dryrun force found) },
      errors => [],
    }, $class;
  }

  sub common_args            { my ( $self, @keys ) = @_; my %args = ( %{$self} ); return @args{@keys}; }
  sub get_config             { return $_[0]->{config}; }
  sub get_force              { return $_[0]->{force}; }
  sub get_create_alb         { return; }
  sub fetch_route53          { return Local::Route53->new( @{ $_[0]->{records} } ); }
  sub fetch_elbv2            { return $_[0]; }
  sub check_result           { return 1; }
  sub describe_load_balancer { return { DNSName => $alb }; }
  sub find_alb               { die "ERROR: No ALBs of type: internet-facing\n" if !$_[0]->{found}; return 'arn:alb'; }
  sub get_alb                { return { DNSName => $alb }; }
  sub log_error              { push @{ $_[0]->{errors} }, $_[1]; return; }
  sub get_logger             { return $_[0]; }
  sub error                  { push @{ $_[0]->{errors} }, $_[1]; return; }
  sub _find_alb_dns_name     { goto &App::FargateStack::Builder::HTTPService::_find_alb_dns_name; }
}

########################################################################
sub check {
########################################################################
  my (%args) = @_;

  my $stack = Local::Stack->new(%args);
  my $ok    = eval { App::FargateStack::Builder::HTTPService::check_domain_conflict($stack) ? 'ok' : 'conflict'; };

  return ( $ok // "died: $EVAL_ERROR", join "\n", @{ $stack->{errors} } );
}

my $address = { Name => "$domain.", Type => 'A',     ResourceRecords => [ { Value => '192.0.2.1' } ] };
my $cname   = { Name => "$domain.", Type => 'CNAME', ResourceRecords => [ { Value => 'other.example.net' } ] };
my $other   = { Name => "$domain.", Type => 'A',     AliasTarget     => { DNSName => 'other-alb.elb.amazonaws.com.' } };
my $ours    = { Name => "$domain.", Type => 'A',     AliasTarget     => { DNSName => "$alb." } };
my $console = { Name => "$domain.", Type => 'AAAA',  AliasTarget     => { DNSName => "dualstack.$alb." } };

subtest 'domain available' => sub {
  my @unrelated = (
    { Name => "$domain.",         Type => 'TXT', ResourceRecords => [ { Value => 'text' } ] },
    { Name => 'www2.example.com.', Type => 'A',  ResourceRecords => [ { Value => '192.0.2.2' } ] },
  );

  my @cases = (
    [ 'no records',           [] ],
    [ 'unrelated records',    \@unrelated ],
    [ 'alias to stack ALB',   [ $ours, $console ], alb   => { arn => 'arn:alb', create => 'true' } ],
    [ 'alias to an ALB that will be reused', [$ours], found => 1 ],
  );

  foreach my $case (@cases) {
    my ( $name, $records, @args ) = @{$case};
    my ( $result, $errors ) = check( records => $records, @args );
    is $result, 'ok', $name;
    is $errors, q{}, 'no errors';
  }
};

subtest 'domain in use' => sub {
  my @cases = (
    [ 'address',                  $address, 'A 192.0.2.1' ],
    [ 'other ALB',                $other,   'A other-alb.elb.amazonaws.com' ],
    [ 'old ALB, new one forced',  $ours,    "A $alb", found => 1, alb => { create => 'true' } ],
    [ 'other ALB, own ALB known', $other,   'A other-alb', alb => { arn => 'arn:alb' } ],
  );

  foreach my $case (@cases) {
    my ( $name, $record, $shown, @args ) = @{$case};

    my ( $result, $errors ) = check( records => [$record], @args );
    like $result, qr/\Adied:.*\Q$shown\E.*--force/xsm, "$name: apply stops";

    ( $result, $errors ) = check( records => [$record], dryrun => '(dryrun)', @args );
    is $result, 'conflict', "$name: plan continues";
    like $errors, qr/\Q$shown\E/xsm, "$name: plan reports record";

    ( $result, $errors ) = check( records => [$record], force => 1, @args );
    is $result, 'conflict', "$name: apply can be forced";
    like $errors, qr/\Q$shown\E/xsm, "$name: replaced value is logged";
  }

  my ($result) = check( records => [$cname], force => 1 );
  like $result, qr/\Adied:.*CNAME\sother[.]example[.]net/xsm, 'CNAME cannot be forced';
  unlike $result, qr/--force/xsm, 'force not suggested';
};

subtest 'differences' => sub {
  my $stack = Local::Stack->new;

  my $diff = \&App::FargateStack::Builder::Utils::display_diffs;

  is $diff->( $stack, 1024, 256, { title => 'cpu' } ), '1024 -> 256', 'simple values';
  is $stack->{errors}->[-1], "\tcpu: 1024 -> 256", 'logged on one line';
  is $diff->( $stack, '256', '256', { title => 'cpu' } ), q{}, 'same value';
  is $diff->( $stack, undef, 'x', { title => 'command' } ), '- -> x', 'new value';

  like $diff->( $stack, ['old'], ['new'], { title => 'list' } ), qr/old.*new/xsm, 'table shows old, then new';
};

done_testing;

1;
