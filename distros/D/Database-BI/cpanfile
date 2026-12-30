# Generated from Makefile.PL using makefilepl2cpanfile

requires 'perl', '5.028000';

requires 'CGI::Info';
requires 'CGI::Lingua', '0.88';   # 0.88 reads the locale (LC_ALL, then LC_MESSAGES, then LANG), which the scripts' messages follow
requires 'CHI';
requires 'Carp';
requires 'Crypt::URandom';   # The login's password salt (script/database-bi password); Windows has no /dev/urandom
requires 'Cwd';   # For realpath() in the data_dir guard (Dashboard.pm)
requires 'DB_File';   # Used in DataSource.pm for Berkeley DB magic-byte detection
requires 'IO::Uncompress::Gunzip';   # DataSource unzips a .gz file (core)
requires 'Database::Abstraction', '0.60';   # 0.60 reads zip archives; 0.56 reads "" inside a quoted field as one quote; 0.55 requires the CSV and XML readers it loads (DBD::CSV, Text::xSV::Slurp, XML::Simple); 0.54 reads a table named data (Export > SQLite); 0.50 added redis_key + standalone-key support; 0.49 added aggregate(); 0.48 added limit/offset support in selectall_arrayref
requires 'Database::Join', '0.012.1';   # 0.012.1 joins tables read from zip archives; 0.011.1: a driver failure always has a message; 0.011.0 added Database::Join::Catalog, through which every table list, column list and SQLite write goes; 0.009.0 added aggregate(), limit/offset/sort_by, dbi_source(); 0.004.0 added backend=>'auto' SQLite spill
requires 'Digest::MD5';   # For Extract.pm fingerprinting (Phase 4.1)
requires 'Digest::SHA';   # HMAC-SHA256 share tokens, and the login's PBKDF2 password hash (core since Perl 5.10)
requires 'Encode';   # Extract.pm and Summary.pm (core, listed for completeness)
requires 'Excel::Writer::XLSX', '1.07';
requires 'Exporter';   # Core
requires 'Fcntl';   # Core; the store lock's flock constants
requires 'File::Path', '2.07';   # For remove_tree in Dashboard.pm at runtime
requires 'File::Spec', '3.40';
requires 'File::Copy';   # Core
requires 'File::Temp';   # Core
requires 'FindBin';   # Core; the scripts' lib path
requires 'Getopt::Long';   # Core; the scripts' options
requires 'HTML::D3', '0.36';   # 0.36 turns a bar chart's x axis names that do not fit; 0.35 takes series colours and an x axis order for a multi-series line; 0.34 turns a heatmap's column names that do not fit; 0.33 turns stacked and combo x axis names that do not fit and keeps a stacked chart's colours steady; 0.32 keeps a heatmap's long row names and the y axis title clear of each other; 0.31 writes the ellipsis on a shortened name as an escape (it was doubly encoded); 0.30 puts a Content-Security-Policy nonce on its scripts; 0.29 colours treemap tiles by a measure, takes a combo scheme and escapes tooltip text; 0.27 stops a label ending the script it is written into; 0.20 added radius_range support for render_scatter_chart_snippet; 0.19 added scatter/stacked/combo/treemap/histogram snippets
requires 'HTML::TableExtract';
requires 'HTML::TagCloud', '0.38';   # word cloud page (/wordcloud)
requires 'HTTP::Message';   # HTTP::Response, for SafeUA's refusals (the dist HTTP::Request comes from)
requires 'HTTP::Request';   # Used by Ask.pm and Summary.pm for LLM API calls (ships with libwww-perl but not core)
requires 'Hash::Util';   # Core; locked rows
requires 'IPC::System::Simple';   # For autodie (:all) in DataSource.pm at runtime
requires 'JSON::PP';   # Boundary.pm reads Nominatim's replies with it (core, declared for completeness)
requires 'LWP::UserAgent';   # Needed for Test::Mojo HTTP testing; LWP::UserAgent::Cached is used by D::A url fetch path
requires 'LWP::UserAgent::Cached';   # Used by Database::Abstraction for URL-backed tables (import_url)
requires 'List::Util', '1.40';
requires 'MIME::Base64', '3.11';   # encode_base64url/decode_base64url in share tokens; the stored password hash
requires 'Mojolicious', '9.49';
requires 'Mojolicious::Plugin::Buffer', '0.001.1';
requires 'Mojolicious::Plugin::TemplateToolkit';
requires 'Net::SFTP::Foreign';
requires 'Object::Configure', '0.25';   # cache_dir for each object that keeps a cache (Database::BI::CacheDir); 0.25: configure($class, \%params), and logger => [] keeps a syslog universal.yml from opening
requires 'PDF::API2', '2.042';   # 2.042 added font(), to_string(), graphics() and the line_width names Pdf.pm uses
requires 'POSIX';   # For floor/ceil in Calc.pm (core module, listed for completeness)
requires 'Params::Get', '0.17';
requires 'Params::Validate::Strict', '0.41';
requires 'Readonly';
requires 'Scalar::Util';   # Used in DataSource.pm (blessed, looks_like_number)
requires 'Socket', '2.010';
requires 'Spreadsheet::ParseXLSX';
requires 'Statistics::LineFit', '0.06';   # the line graph's trend line
requires 'Statistics::Lite', '3.62';   # the line graph's min, max and mean when not pushed to SQL
requires 'Storable';   # Core; Boundary.pm's dclone
requires 'Sub::Protected', '0.03';
requires 'Text::CSV';   # Files with no header row; script/bi-alert's fallback reader when Database::Abstraction cannot open the file
requires 'Time::HiRes';   # Core
requires 'URI';   # _is_safe_url's early check of an import URL
requires 'Unicode::Normalize';   # Dashboard.pm's table sort folds accents (core)
requires 'XML::Simple';   # DMARC-style XML documents (DataSource::_xml_table); D::A reads XML with it too
requires 'version', '0.77';
recommends 'AmberDB';   # AmberDB tables; D::A 0.59 and DB_File read them
recommends 'DBD::MariaDB';
recommends 'Geo::Coder::Free', '0.48';
recommends 'Geo::Coder::List', '0.39';
recommends 'Geo::Coder::OSM', '0.03';
recommends 'HTML::OSM', '0.20';
recommends 'LWP::UserAgent::Throttled', '0.14';
recommends 'Text::CSV_XS';

on 'test' => sub {
	requires 'DBD::CSV';
	requires 'DBI';   # SQLite fixtures; the application itself uses Database::Join::Catalog
	requires 'JSON::MaybeXS';   # The browser tests speak Marionette and decode its frames
	requires 'Test::DescribeMe';   # Author tests (t/pod.t, t/manifest.t, t/version.t) declare themselves with this; the tools they need are optional and skipped without them
	requires 'Test::Memory::Cycle';
	requires 'Test::Mockingbird', '0.14';
	requires 'Test::Mojo';
	requires 'Geo::Location::Point';   # t/lib/BI/Test/Nominatim.pm
	requires 'Test::Most';
	requires 'Test::Needs';
	requires 'Test::NoShadow';   # t/noshadow.t
	requires 'Test::Permissions', '0.001.2';
	requires 'Test::Returns', '0.005';
	requires 'Test::Without::Module';
requires 'Test::Which';   # t/gzip.t
requires 'IO::Compress::Gzip';   # t/gzip.t (core)
	requires 'Text::xSV::Slurp';
	recommends 'DBD::MariaDB';
	recommends 'Redis';
};

on 'develop' => sub {
	requires 'Devel::Cover';
	requires 'Perl::Critic';
	requires 'Test::CheckManifest';
	requires 'Test::Pod';
	requires 'Test::Pod::Coverage';
	requires 'Test::Version';
};
