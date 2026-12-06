#!/usr/bin/env perl
# k88: "-o yaml" in kube_client and kube_watch, written with YAML::PP instead
# of libyaml. Pinned:
#
# - UTF-8 bytes on STDOUT, exactly once: no "Wide character in print", no
#   double encoding.
# - Booleans as true/false. The libyaml writer printed a JSON boolean as
#   "!!perl/scalar:JSON::PP::Boolean 1", which neither kubectl nor any other
#   YAML reader outside Perl takes for a boolean.
# - A string that a YAML 1.1 reader (kubectl's) would resolve to something
#   else - yes, on, 1.0, 0644 - is quoted. It left yes and on bare.
#   It is the same output as IO::K8s's to_yaml.
use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Encode ();
use JSON::MaybeXS ();
use YAML::PP;

use Kubernetes::REST::CLI;
use Kubernetes::REST::CLI::Watch;
use Kubernetes::REST::WatchEvent;
use IO::K8s;

# Run $code with STDOUT going into a byte string; return it and the warnings.
sub stdout_of {
    my ($code) = @_;
    my ($output, @warnings) = ('');
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    open my $saved, '>&', \*STDOUT or die "dup STDOUT: $!";
    {
        local *STDOUT;
        open STDOUT, '>', \$output or die "STDOUT to scalar: $!";
        $code->();
        close STDOUT;
    }
    open STDOUT, '>&', $saved or die "restore STDOUT: $!";
    return ($output, \@warnings);
}

# What kubectl does with the output: YAML 1.1 rules.
my $yaml11 = YAML::PP->new(schema => ['YAML1_1'], boolean => 'JSON::PP');

my %LABELS = (
    city    => 'München',
    answer  => 'yes',
    switch  => 'on',
    version => '1.0',
    mode    => '0644',
    truth   => 'true',
);

my $pod = IO::K8s->new->struct_to_object('IO::K8s::Api::Core::V1::Pod', {
    apiVersion => 'v1',
    kind       => 'Pod',
    metadata   => { name => 'web', namespace => 'default', labels => { %LABELS } },
    spec       => {
        hostNetwork => JSON::MaybeXS::JSON()->true,
        containers  => [ { name => 'app', image => 'nginx' } ],
    },
});

# The same document as the cluster's JSON, decoded the way the client does.
my $raw = JSON::MaybeXS->new(utf8 => 1)->decode(
    Encode::encode('UTF-8', JSON::MaybeXS->new->encode($pod->TO_JSON)),
);

sub check_output {
    my ($output, $warnings, $doc) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;

    is scalar(@$warnings), 0, 'no warning (no "Wide character")' or diag explain $warnings;
    like $output, qr/M\xC3\xBCnchen/, 'ü is UTF-8 bytes';
    unlike $output, qr/\xC3\x83/, 'and not encoded twice';
    unlike $output, qr/!!perl/, 'no Perl-specific tags';

    my $text = Encode::decode('UTF-8', $output, Encode::FB_CROAK);
    my ($data) = grep { defined } $yaml11->load_string($text);
    $data = $data->{object} if $doc eq 'event';

    is_deeply $data->{metadata}{labels}, \%LABELS,
        'every label value reads back as the same string under YAML 1.1';
    ok ref $data->{spec}{hostNetwork} && $data->{spec}{hostNetwork},
        'hostNetwork reads back as a boolean true';
}

subtest 'kube_client -o yaml' => sub {
    my $cli = Kubernetes::REST::CLI->new(output => 'yaml');
    my ($output, $warnings) = stdout_of(sub { $cli->format_output($pod) });
    check_output($output, $warnings, 'object');
    is Encode::decode('UTF-8', $output), $pod->to_yaml, 'the same YAML as to_yaml';
};

subtest 'kube_watch -o yaml' => sub {
    my $w = Kubernetes::REST::CLI::Watch->new(kubeconfig => '/dev/null', output => 'yaml');
    my $event = Kubernetes::REST::WatchEvent->new(type => 'MODIFIED', object => $pod, raw => $raw);
    my ($output, $warnings) = stdout_of(sub { $w->_handle_event($event) });
    check_output($output, $warnings, 'event');
    like $output, qr/^type: MODIFIED$/m, 'the event type';
    like $output, qr/^---\n\z/m, 'closed by a document separator';
};

done_testing;
