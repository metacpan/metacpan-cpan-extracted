# Test origin: AI
use Test2::V0;
use lib 't/lib';

use File::Temp qw/tempdir/;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;
use Test2::Harness::UI::CPANImporter;

# Reads the index files from a local directory in place of cpan.org.
my $DIR = tempdir(CLEANUP => 1);
{
    no warnings 'redefine';
    *Test2::Harness::UI::CPANImporter::download = sub { "$DIR/$_[1]" };
}

sub write_file {
    my ($name, @lines) = @_;
    open(my $fh, '>', "$DIR/$name") or die "Could not write '$DIR/$name': $!";
    print $fh map { "$_\n" } @lines;
    close($fh) or die "Could not write '$DIR/$name': $!";
}

write_file(
    '02packages.details.txt',
    'File:         02packages.details.txt',
    'Line-Count:   4',
    '',
    'Foo::Bar        1.0  A/AL/ALICE/Foo-Bar-1.0.tar.gz',
    'Foo::Bar::Baz   1.0  A/AL/ALICE/Foo-Bar-1.0.tar.gz',
    'Other::Mod      2.0  B/BO/BOB/Other-Mod-2.0.tar.gz',
    'Third::Mod      3.0  C/CA/CAROL/Third-Mod-3.0.tar.gz',
);

write_file(
    '06perms.txt',
    'File:        06perms.txt',
    'Description: CSV file of upload permission to the CPAN per namespace',
    '',
    'Foo::Bar,ALICE,f',
    'Foo::Bar::Baz,ALICE,c',
    'Foo::Bar,DAVE,c',
    'Other::Mod,BOB,f',
    'Third::Mod,CAROL,f',
    'Not::Indexed,ALICE,f',
);

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = new_database($db, 'cpan_import');
    my $orm    = $config->orm;

    my %users = map { ($_ => $orm->insert(users => {username => $_})->field('user_id')) } qw/alice bob carol dave/;
    $orm->insert(email => {user_id => $users{alice}, local => 'alice', domain => 'cpan.org',    verified => 1});
    $orm->insert(email => {user_id => $users{bob},   local => 'BOB',   domain => 'cpan.org',    verified => 0});
    $orm->insert(email => {user_id => $users{carol}, local => 'carol', domain => 'example.com', verified => 1});
    $orm->insert(email => {user_id => $users{dave},  local => 'Dave',  domain => 'CPAN.org',    verified => 1});

    my $old    = $orm->insert(projects => {name => 'Old-Dist'})->field('project_id');
    my $manual = $orm->insert(projects => {name => 'Manual'})->field('project_id');
    $orm->insert(permissions => {project_id => $old, user_id => $users{alice}, cpan_batch => 1});
    $orm->insert(permissions => {project_id => $manual, user_id => $users{bob}});

    my $perms = sub {
        [sort map { join ':' => $orm->find(projects => $_->field('project_id'))->field('name'), $orm->find(users => $_->field('user_id'))->field('username'), defined($_->field('cpan_batch')) ? 'cpan' : 'manual' } $orm->handle('permissions')->all];
    };

    my $expect = ['Foo-Bar:alice:cpan', 'Foo-Bar:dave:cpan', 'Manual:bob:manual'];

    Test2::Harness::UI::CPANImporter->new(config => $config)->run;
    is($perms->(),                                                     $expect,                       "Verified cpan.org authors get their dists, older CPAN permissions go, and others stay");
    is([sort map { $_->field('name') } $orm->handle('projects')->all], [qw/Foo-Bar Manual Old-Dist/], "Only the dists of known authors become projects");

    Test2::Harness::UI::CPANImporter->new(config => $config)->run;
    is($perms->(),                      $expect, "A second import updates the same permissions");
    is($orm->handle('projects')->count, 3,       "and adds no project");
};

done_testing;
