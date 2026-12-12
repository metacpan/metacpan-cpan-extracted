use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Replay;
use Test::More;

# What a server says of itself and how it is set up, against what each server answered
# when the module itself asked. tools/lib/Capture/Module/Server.pm made the recording, and
# this makes the same calls in the same order: a step added, removed or moved there has
# to be here too.

my $NUMBER_OPTION  = 'Log_ActiveLog_Lines';
my $BOOLEAN_OPTION = 'General_TrayBar';
my $NO_SUCH_OPTION = 'No_Such_Option';
my $NO_SUCH_PLUGIN = '00000000-0000-0000-0000-000000000000';
my @SECTIONS       = qw(general InReq DropReq OutResp OutReq InResp);

my %WAY = (
  v1 => { file => 56, statistics => 'GET /status?format=xml', clear => 'POST /clearcache' },
  v2 => { file => 57, statistics => 'GET /v2/statistics',     clear => 'DELETE /v2/cache' },
);

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

# What was asked of the server since the last time this was called.
sub asked_since {
  my ($replay, $mark) = @_;
  my @requests = $replay->requests;
  my @new      = @requests[${$mark} .. $#requests];
  ${$mark} = @requests;
  return [map { $_->method . q{ } . $_->uri->path_query } @new];
}

sub sent {
  my ($replay) = @_;
  return JSON::PP->new->utf8->decode(($replay->requests)[-1]->content);
}

sub statistics_and_cache {
  my ($dns, $way, $asked) = @_;
  my $statistics = $dns->statistics;
  is_deeply(
    $asked->(),
    [$way->{statistics}],
    'the statistics are asked for, and nothing before them'
  );
  is_deeply([map { $_->{ID} } @{ $statistics->{Sections} }], \@SECTIONS, 'and have their sections');

  my ($general) = @{ $statistics->{Sections} };
  is($general->{Text}, 'General Status', 'a section has its title');
  my %item = map { $_->{ID} => $_ } @{ $general->{Items} };
  is_deeply(
    $item{state},
    { ID => 'state', Text => 'Current state', Value => 1, ValueText => 'Running' },
    'and its items, some with their value in words'
  );
  is_deeply([sort keys %{ $item{zones} }], [qw(ID Text Value)], 'and some without');
  my @values = map { $_->{Value} } map { @{ $_->{Items} } } @{ $statistics->{Sections} };
  is(scalar(grep { !defined || ref || !/\A\d+\z/ } @values), 0, 'every value is a number');
  is(JSON::PP->new->encode([$item{uptime}{Value}]) =~ /"/ ? 'a text' : 'a number',
    'a number', 'and not the text of one');

  is($dns->clear_cache, undef, 'the cache is cleared');
  is_deeply($asked->(), [$way->{clear}], 'in the way of the API');
  return;
}

sub options {
  my ($dns, $replay, $asked) = @_;
  my $options = $dns->options;
  is_deeply($asked->(), ['GET /v2/options'], 'the options are asked for');
  cmp_ok(scalar(keys %{$options}), '>', 90, 'and are many');
  is(ref $options->{$BOOLEAN_OPTION}, q{}, 'with 1 and 0 for true and false');
  my ($lines, $shown) = @{$options}{ $NUMBER_OPTION, $BOOLEAN_OPTION };

  is($dns->set_options($NUMBER_OPTION => $lines + 1), undef, 'an option is changed');
  is_deeply(
    $asked->(),
    ['GET /v2/options', 'PATCH /v2/options'],
    'after a look at the ones there are'
  );
  is_deeply(sent($replay), { $NUMBER_OPTION => $lines + 1 }, 'and is all that is sent');
  is($dns->options->{$NUMBER_OPTION}, $lines + 1, 'the server has its new value');

  $dns->set_options($NUMBER_OPTION => "$lines", $BOOLEAN_OPTION => $shown);
  my $content = ($replay->requests)[-1]->content;
  is(
    $content,
    qq({"$BOOLEAN_OPTION":) . ($shown ? 'true' : 'false') . qq(,"$NUMBER_OPTION":$lines}),
    'a number given as a text is sent as a number, and 1 or 0 as true or false'
  );
  is_deeply($dns->options, $options, 'the options are as they were');

  $asked->();
  my $error = error_of(sub { $dns->set_options($NO_SUCH_OPTION => 1) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'an option the server does not have');
  is($error->argument, $NO_SUCH_OPTION,                              'is named');
  is($error->message,  "The server has no option '$NO_SUCH_OPTION'", 'and said not to be there');
  is_deeply($asked->(), ['GET /v2/options'], 'instead of sent, which the server would not mind');
  return;
}

sub ip_block {
  my ($dns, $replay, $asked) = @_;
  my $blocking = $dns->ip_block;
  is_deeply($asked->(),               ['GET /v2/ipblock'], 'the IP blocking is asked for');
  is_deeply([sort keys %{$blocking}], [qw(AutoBlock Blocked Trusted)], 'and has its three parts');
  my ($requests, $enabled) = @{ $blocking->{AutoBlock} }{qw(MaxReqs Enabled)};
  is(ref $enabled, q{}, 'with 1 and 0 for true and false');

  is($dns->set_ip_block(AutoBlock => { MaxReqs => $requests + 1 }), undef, 'a setting is changed');
  is_deeply($asked->(), ['GET /v2/ipblock', 'PUT /v2/ipblock'], 'after a look at what there is');
  my $whole = sent($replay);
  is($whole->{AutoBlock}{MaxReqs}, $requests + 1, 'which is sent back with the change');
  is_deeply(
    [sort keys %{ $whole->{AutoBlock} }],
    [sort keys %{ $blocking->{AutoBlock} }],
    'and with the rest of what it is part of'
  );
  ok(JSON::PP::is_bool($whole->{AutoBlock}{Enabled}), 'true and false as they came');
  is_deeply(
    [@{$whole}{qw(Blocked Trusted)}],
    [@{$blocking}{qw(Blocked Trusted)}],
    'and the other parts'
  );
  is($dns->ip_block->{AutoBlock}{MaxReqs}, $requests + 1, 'the server has the new value');

  $dns->set_ip_block(AutoBlock => { MaxReqs => $requests, Enabled => $enabled });
  ok(JSON::PP::is_bool(sent($replay)->{AutoBlock}{Enabled}), '1 or 0 is sent as true or false');
  is_deeply($dns->ip_block, $blocking, 'the IP blocking is as it was');
  return;
}

sub plugins {
  my ($dns, $replay, $asked) = @_;
  $asked->();
  my $plugins = $dns->plugins;
  is_deeply($asked->(),            ['GET /v2/plugins'], 'the plug-ins are asked for');
  is_deeply($plugins->{Instances}, [],                  'and there are none');

  is($dns->set_plugins(Instances => $plugins->{Instances}), undef, 'the plug-ins are sent');
  is_deeply($asked->(), ['GET /v2/plugins', 'PUT /v2/plugins'], 'after a look at what there is');
  is_deeply(
    [sort keys %{ sent($replay) }],
    [sort keys %{$plugins}],
    'with everything the server has of them'
  );

  my $error = error_of(sub { $dns->plugin_state($NO_SUCH_PLUGIN) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'the state of a plug-in that is not there');
  is($error->status, 404, q{with the server's own 404});
  is_deeply($asked->(), ["GET /v2/plugins/$NO_SUCH_PLUGIN/state"], 'to a request for it');
  return;
}

sub run {
  my ($name, $api) = @_;
  my $replay = Local::Replay->new(server => $name, group => "module-server-$api");
  my $dns    = $replay->client(api => $api);
  my $mark   = 0;
  my $asked  = sub { return asked_since($replay, \$mark) };

  statistics_and_cache($dns, $WAY{$api}, $asked);
  if ($api eq 'v2') {
    options($dns, $replay, $asked);
    ip_block($dns, $replay, $asked);
    plugins($dns, $replay, $asked);
  }
  is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  return;
}

# 8.0 has both APIs, and a recording of each.
for my $api (qw(v1 v2)) {
  my $recording = "$WAY{$api}{file}-module-server-$api.json";
  for my $name (grep { -e "t/fixtures/capture/$_/$recording" } Local::Replay->servers) {
    subtest "through the API $api of $name" => sub { run($name, $api) };
  }
}

# Every item of the statistics with its section, and with the keys it has.
sub items_of {
  my ($statistics) = @_;
  my @items;
  for my $section (@{ $statistics->{Sections} }) {
    push @items,
      map { join q{ }, @{$section}{qw(ID Text)}, @{$_}{qw(ID Text)}, sort keys %{$_} }
      @{ $section->{Items} };
  }
  return \@items;
}

sub zones_in {
  my ($statistics) = @_;
  my ($zones)      = grep { $_->{ID} eq 'zones' } @{ $statistics->{Sections}[0]{Items} };
  return $zones->{Value};
}

subtest 'the same statistics, read through each API of one server' => sub {
  my $replay = Local::Replay->new(server => '8.0', group => 'both-server');
  my $by_v2  = $replay->client(server_version => '8.0')->statistics;
  my $by_v1  = $replay->client(server_version => '8.0', api => 'v1')->statistics;
  cmp_ok(scalar @{ items_of($by_v2) }, '>', 20, 'through v2, with their sections and items');
  is_deeply(items_of($by_v1), items_of($by_v2), 'and the same ones through v1');
  is(zones_in($by_v1), zones_in($by_v2), 'with the same values where time does not change them');
  is(zones_in($by_v1), 1,                'such as the one zone the server had');
  ok(!exists $by_v1->{ReqPerSec} && @{ $by_v2->{ReqPerSec} } == 60,
    'the requests of each second are only in v2');
};

done_testing;
