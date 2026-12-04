use strict;
use warnings;
use lib 'lib';
use lib $ENV{KELIVELA_OPEN_SDK_PATH} . '/lib';
use KelivelaOpen;
use Praxo::Adapters::Kelivela;
use JSON::PP ();
use MIME::Base64 qw(encode_base64 decode_base64);

my %files;
my $transport = sub {
    my ($method, $url, $headers, $body) = @_;
    my ($path, $query) = $url =~ m{/sandbox/v1([^?]*)(?:\?(.*))?$};
    my %query = map { split /=/, $_, 2 } split /&/, ($query // '');
    my $target = $query{path} // '';
    my $send = sub { my ($s, $p) = @_; ($s, defined $p ? JSON::PP->new->canonical->encode($p) : '') };
    if ($path =~ m{/files$}) {
        if ($method eq 'PUT') {
            $files{$target} = decode_base64(JSON::PP->new->decode($body)->{contentBase64});
            return $send->(200, { path => $target, name => $target, size => 5 });
        }
        if ($method eq 'DELETE') { delete $files{$target}; return $send->(204, undef); }
        return $send->(200, { path => $target, name => $target,
            contentBase64 => encode_base64($files{$target}, '') });
    }
    return $send->(200, { id => 'op-1', sandboxId => 'sbx-1', kind => 'command',
        state => 'succeeded', exitCode => 0, stdout => 'ok' }) if $path =~ m{/operations/};
    return $send->(202, { id => 'op-1', sandboxId => 'sbx-1', kind => 'command', state => 'queued' })
        if $path =~ m{/operations$};
    return $send->(200, { entries => [] }) if $path =~ m{/entries$};
    return $send->(404, { error => { code => 'NOT_FOUND' } });
};

my $client = KelivelaOpen->new('http://127.0.0.1:18080', 'token', $transport);
my $session = bless { client => $client, sandbox => { id => 'sbx-1' }, cleanup => 'destroy' },
    'Praxo::Adapters::Kelivela';
my %tools = map { $_->name => $_ } $session->tools;
die 'tools' unless join(',', sort keys %tools) eq 'fs.delete,fs.execute,fs.list,fs.read,fs.write';
$tools{'fs.write'}->invoke({ path => 'a.txt', content => 'hello' });
die 'read' unless $tools{'fs.read'}->invoke({ path => 'a.txt' })->{content} eq 'hello';
die 'execute' unless $tools{'fs.execute'}->invoke({ command => ['echo', 'ok'] })->{stdout} eq 'ok';
$tools{'fs.delete'}->invoke({ path => 'a.txt' });
print "Perl KELIVELA adapter self-test passed\n";
