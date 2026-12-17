requires 'perl', '5.014';

requires 'Moo',        '2.000000';
requires 'Type::Tiny', '1.000000';
requires 'Path::Tiny', '0.100';

# core modules, listed explicitly
requires 'JSON::PP';
requires 'Digest::SHA';
requires 'Getopt::Long';
requires 'Carp';
requires 'Scalar::Util';
requires 'POSIX';
requires 'IO::Compress::Zip';

on 'test' => sub {
    requires 'Test::More', '0.96';
    requires 'FindBin';
};

# Optional, never required. These enable HTTPS lookups (ORCID, ontologies)
# and YAML sample sheets; the distribution installs and works without them.
feature 'https', 'HTTPS metadata lookups (ORCID, ontology terms)' => sub {
    recommends 'IO::Socket::SSL';
    recommends 'Net::SSLeay';
};
feature 'yaml', 'YAML sample-sheet / config support' => sub {
    recommends 'YAML::PP';
};
