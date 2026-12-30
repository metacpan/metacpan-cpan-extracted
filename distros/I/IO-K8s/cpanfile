requires 'perl', '5.012';
# Constructors croak from 2.002002 on, so a missing required argument is
# reported at the caller's line (2.000000 reports it inside the generated
# constructor).
requires 'Moo', '2.002002';
requires 'Type::Tiny', '2.000000';
requires 'JSON::MaybeXS', '1.004000';
requires 'Module::Runtime';
# Before 0.023 the dumper writes equal booleans as an anchor and an alias.
requires 'YAML::PP', '0.023';
requires 'Sub::Util', '1.40';
requires 'Import::Into';
requires 'Package::Stash';
requires 'namespace::clean';
requires 'Net::IP';
# croak ends its messages with a full stop, as die does, from 1.25 on
# (perl 5.14 ships 1.20).
requires 'Carp', '1.25';

on 'test' => sub {
    # subtest without a plan of its own (perl 5.10 ships 0.92)
    requires 'Test::More', '0.98';
    # File::Temp->newdir (perl 5.10.0 ships 0.18)
    requires 'File::Temp', '0.19';
    requires 'Test::Exception';
    requires 'Test::Deep';
    requires 'Path::Tiny';
};
