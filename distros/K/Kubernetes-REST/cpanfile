# MooX::Options needs Getopt::Long::Descriptive, which needs perl 5.012;
# IO::K8s asks the same.
requires 'perl', '5.012';

requires 'LWP::UserAgent';
requires 'LWP::Protocol::https';
requires 'IO::Socket::SSL';
requires 'IO::K8s', '1.114';
# protect_argv, which Kubernetes::REST::CLI::Watch passes on import, first
# appeared in 4.000.
requires 'MooX::Options', '4.000';
requires 'Moo';
requires 'MooX::Cmd';
requires 'Types::Standard';
requires 'JSON::MaybeXS';
# Kubernetes::REST::Kubeconfig reads kubeconfig files with it and the CLI
# writes --output yaml with it. 0.026 added duplicate_keys, which the
# kubeconfig reader passes so a repeated key keeps loading as its last value;
# 0.023, IO::K8s's minimum, dies on that option.
requires 'YAML::PP', '0.026';
requires 'Path::Tiny';
requires 'Module::Runtime';
requires 'namespace::clean';
requires 'Throwable';
# Kubernetes::REST::HTTPTinyIO, the backend without the LWP tree. A requires,
# not left to core: HTTP::Tiny is core only from perl 5.14, below the 5.012
# minimum above. From 0.055 on HTTP::Tiny dies when a custom CA file is missing
# or unreadable; before, it fell back to the system bundle, so a mistyped
# ssl_ca_file went unnoticed. 0.056 is the first release checked in its
# source; first core in perl 5.24 (5.22 ships 0.054).
requires 'HTTP::Tiny', '0.056';

# Debug helper named in the POD of Kubernetes::REST::LWPIO, never loaded.
suggests 'LWP::ConsoleLogger';

on test => sub {
  # subtest without a plan of its own (perl 5.10 ships 0.72)
  requires 'Test::More', '0.98';
  requires 'Test::Exception';
};
