use strict;
use warnings;
use Test::More;
BEGIN { $ENV{PERL_JSON_BACKEND} ||= "JSON::backportPP"; }

use JSON;

# void context only appends, as in JSON::XS; the next parsing call checks max_size
{
    my $json = JSON->new->max_size(1024);
    $json->incr_parse('"');
    SKIP: { skip "not for $JSON::BackendModule", 1 if $JSON::BackendModule eq 'Cpanel::JSON::XS';
    eval { $json->incr_parse('a' x 65536) };
    is $@, '', 'void context does not check max_size';
    }
    SKIP: { skip "requires $JSON::BackendModule 2.97001 or newer", 1 if $JSON::BackendModulePP and eval $JSON::BackendModulePP->VERSION < 2.97001;
    SKIP: { skip "not for $JSON::BackendModule", 1 if $JSON::BackendModule eq 'Cpanel::JSON::XS';
    eval { my $value = $json->incr_parse };
    like $@, qr/65537 bytes size, but max_size is set to 1024/, 'the next scalar call enforces max_size';
    }
    }
    $json->incr_reset;
    is_deeply scalar $json->incr_parse('[]'), [], 'incr_reset recovers';
}

# a complete text is still measured on its own
{
    my $json = JSON->new->max_size(5);
    eval { my @values = $json->incr_parse('[12345]') };
    like $@, qr/7 bytes size, but max_size is set to 5/, 'an oversized complete text is rejected';
}

done_testing;
