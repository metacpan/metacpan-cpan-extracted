use v5.36;
use Test2::V0;
use CPAN::InGit;
use Git::Raw;
use File::Temp;
use Test::Mojo;
use Mojo::File qw(path);
use Log::Any '$log';

=head1 DESCRIPTION

This validates the adapter that relays Log::Any messages into the Mojolicious log

=cut

my $dir= File::Temp->newdir;
Git::Raw::Repository->init($dir, 1);
local @ARGV= ('--git-dir', "$dir");
my $app= Test::Mojo->new(path('bin/cpangit-server'))->app;
my $logger= $app->log;
my @messages;
$logger->unsubscribe('message');
$logger->on(message => sub ($self, @args) { push @messages, \@args });
$logger->level('info');

ok( !$log->is_debug, 'debug disabled at info level' );
ok( $log->is_notice, 'notice enabled at info level' );
$log->debug('hidden');
$log->notice('started');
$log->warningf('missing %s', 'file');
$logger->level('fatal');
ok( !$log->is_error, 'level changes take effect immediately' );
ok( $log->is_critical, 'critical maps to fatal' );
$log->error('hidden');
$log->emergency('stopped');
is( \@messages, [
   [info => 'started'],
   [warn => 'missing file'],
   [fatal => 'stopped'],
], 'application logger receives formatted messages at the mapped levels' );

done_testing;
