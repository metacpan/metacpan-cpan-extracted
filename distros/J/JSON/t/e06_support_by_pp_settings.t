use strict;
use warnings;
use Test::More;

# settings must survive when -support_by_pp replaces an XS object with a
# JSON::PP object; only meaningful with an XS backend
BEGIN { $ENV{PERL_JSON_BACKEND} ||= 'JSON::XS,Cpanel::JSON::XS,JSON::PP'; }

use JSON -support_by_pp;

plan skip_all => "not for $JSON::BackendModule" unless JSON->backend->is_xs;

SKIP: {
    skip 'no boolean_values', 2
        unless $JSON::BackendModule->can('boolean_values') and JSON::PP->can('boolean_values');
    my $json = JSON->new->boolean_values('no', 'yes')->allow_singlequote(1);
    is ref $json, 'JSON::PP', 'the object was replaced with JSON::PP';
    is_deeply $json->decode('[true,false]'), ['yes', 'no'], 'boolean_values is kept';
}

SKIP: {
    skip 'no allow_tags', 1 unless JSON->backend->can('allow_tags') and JSON::PP->can('allow_tags');
    {
        package Tagged;
        sub THAW { my ($class, $format, @args) = @_; bless [@args], $class }
    }
    my $json = JSON->new->allow_tags(1)->allow_singlequote(1);
    my $value = eval { $json->decode(q{("Tagged")[1]}) };
    is_deeply $value, bless([1], 'Tagged'), 'allow_tags is kept';
}

# filters cannot be copied; set after JSON::PP-only flags, they work
{
    my $json = JSON->new->allow_singlequote(1)->filter_json_object(sub {
        die "rejected\n" if exists $_[0]{admin};
        return;
    });
    eval { $json->decode(q({'admin':1})) };
    is $@, "rejected\n", 'a filter set after a JSON::PP-only flag is used';
}

{
    my $json = JSON->new->filter_json_object(sub { [5] });
    isnt ref $json, 'JSON::PP', 'objects without PP-only settings stay XS';
    is_deeply scalar $json->decode('{}'), [5], 'and filters work on them';
}

done_testing;
