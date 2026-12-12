use v5.38;
use Test::Most;
use MCP::Server::KnowledgeStore::Store;

plan skip_all => 'set TEST_ONLINE to a disposable postgres connection string'
  unless $ENV{TEST_ONLINE};

my $store = MCP::Server::KnowledgeStore::Store->new(pg => $ENV{TEST_ONLINE});
$store->pg->db->query('DROP SCHEMA IF EXISTS public CASCADE');
$store->pg->db->query('CREATE SCHEMA public');
$store->migrate;

subtest 'revisioned entries keep history, tags and search after rename' =>
  sub {
  for my $kind (qw(memory skill spec)) {
    my $old_name = "obsoletezz${kind}";
    my $new_name = "freshzz${kind}";
    my %opts     = (project => 'old-project');
    $opts{type} = 'project' if $kind eq 'memory';
    $store->save($kind, $old_name, 'First body',  %opts);
    $store->save($kind, $old_name, 'Second body', %opts);

    eq_or_diff $store->rename($kind, $old_name, $new_name),
      { name => $new_name }, "$kind renamed";
    ok !$store->get($kind, $old_name), 'old name no longer resolves';
    is $store->get($kind, $new_name, 1)->{body}, 'First body',
      'older revision remains readable';
    is $store->get($kind, $new_name)->{revision}, 2, 'head revision unchanged';
    is scalar @{ $store->search($kind, $new_name) }, 1,
      'new name is searchable';
    is scalar @{ $store->search($kind, $old_name) }, 0,
      'old name is absent from search';
    my $collision = eval {
      $store->save($kind, "taken-$kind", 'Taken', %opts);
      $store->rename($kind, $new_name, "taken-$kind");
      1;
    };
    ok !$collision, 'collision rejected';
    like $@, qr/already exists/, 'collision error is clear';
    is $store->get($kind, $new_name)->{revision}, 2,
      'collision leaves original intact';
  }
  };

subtest 'project rename preserves every association' => sub {
  $store->save_agent('rename-agent', 'Agent body');
  $store->tag_agent('rename-agent', 'old-project');
  $store->rename_project('old-project', 'new-project');
  ok !$store->get_project('old-project'), 'old project name is gone';
  ok $store->get_project('new-project'),  'new project name resolves';
  ok scalar(grep { $_->{name} eq 'freshzzskill' }
      @{ $store->list('skill', 'new-project') }),
    'skill tag follows project';
  ok scalar(grep { $_->{name} eq 'freshzzspec' }
      @{ $store->list('spec', 'new-project') }),
    'spec follows project';
  is scalar @{ $store->list_agents('new-project') }, 1,
    'agent tag follows project';
};

subtest 'agent rename preserves tags' => sub {
  $store->rename_agent('rename-agent', 'renamed-agent');
  ok !$store->get_agent('rename-agent'), 'old agent name is gone';
  eq_or_diff $store->get_agent('renamed-agent')->{projects},
    ['new-project'], 'tag follows agent';
};

done_testing;
