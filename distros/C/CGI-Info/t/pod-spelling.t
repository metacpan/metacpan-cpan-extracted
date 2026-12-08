#!perl

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Needs 'Test::Spelling';

Test::Spelling->import();

add_stopwords(<DATA>);
all_pod_files_spelling_ok();

__END__
AnnoCPAN
CPAN
CPANTS
GPL
MetaCPAN
FCGI
POSTing
Tmpdir
WAF
XSS
cgi
documentroot
mustleak
param
params
tmpdir
www
CDATA
ClaudeBot
DTD
FastCGI
GPTBot
PSEUDOCODE
PerplexityBot
ai
macOS
Alibaba
entrancy
