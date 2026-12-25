package CPAN::InGit::Server;
our $VERSION = '0.012'; # VERSION
# ABSTRACT: A Mojolicious::Controller that serves the ArchiveTrees from a git repo


use Carp;
use Scalar::Util 'refaddr', 'blessed';
use JSON::PP;
use Time::Piece;
use Log::Any '$log';
use IO::Compress::Gzip qw( gzip $GzipError );
use CPAN::InGit;
use CPAN::InGit::DistTree;
use CPAN::InGit::MutableTree;
BEGIN { *_is_unsafe_path= *CPAN::InGit::MutableTree::_is_unsafe_path; }

use File::ShareDir ();
use Mojo::File 'path';
use Mojo::Util 'url_escape';
use Digest::SHA 'sha1_hex';
use Mojo::URL;
use Mojo::Date;
use Mojolicious::Static;
use Mojo::Base 'Mojolicious::Controller';
use version ();
use v5.36;


sub cpan_repo($c) { $c->stash('cpan_repo') }

# Resolve each namespace directly, without falling back to another namespace.
sub _tree_object($class, $repo, $tree_name, $serve= { tag => 1, commit => 1 }) {
   return undef unless defined $tree_name
      && $tree_name =~ m{\A~(branch|tag|commit)/([^/]+)\z};
   my ($kind, $name)= ($1, $2);
   return undef unless $kind eq 'branch' || $serve->{$kind};
   $name =~ tr{~}{/};
   return eval {
      $kind eq 'branch'? $repo->lookup_branch($name)
      : $kind eq 'tag'? Git::Raw::Reference->lookup("refs/tags/$name", $repo->git_repo)
      : $name =~ /\A[0-9a-fA-F]{40}\z/? Git::Raw::Commit->lookup($repo->git_repo, $name)
      : undef;
   };
}

sub archive_tree($c) {
   $c->stash->{archive_tree} //= $c->_archive_tree_for($c->tree_name);
}

# Counts uses of cached trees, to find the least recently used.
our $cache_clock= 0;

# The upstream_url of a mirror comes from its branch, which might have been fetched from someone
# else, and the server would request it on behalf of anonymous clients and return the response.
# Serve a mirror whose upstream the person running the server didn't allow (see
# CPAN::InGit->allowed_upstreams) without fetching anything, rather than failing requests.
sub _restrict_upstream($class, $atree) {
   return $atree unless $atree->can('upstream_url') && defined $atree->upstream_url;
   my $repo= $atree->parent;
   if (defined $atree->upstream_backup_url
      && !$repo->is_allowed_upstream($atree->upstream_backup_url)
   ) {
      $log->warnf("Ignoring upstream_backup_url '%s' of tree '%s', which is not an allowed upstream",
         $atree->upstream_backup_url, $atree->name);
      $atree->upstream_backup_url(undef);
   }
   if ($atree->autofetch && !$repo->is_allowed_upstream($atree->upstream_url)) {
      $log->warnf("Disabling autofetch of tree '%s', because upstream_url '%s' is not an allowed upstream",
         $atree->name, $atree->upstream_url);
      $atree->autofetch(0);
   }
   return $atree;
}

sub _archive_tree_for($c, $tree_name) {
   return undef unless defined $tree_name;
   my $cache= $c->tree_cache;
   my $object= $c->_tree_object($c->cpan_repo, $tree_name, $c->_served_kinds);
   my $current_tree= $object && eval { $c->cpan_repo->lookup_tree($object) };
   # One cache entry per commit, however the hex digits of its id are cased
   $tree_name= lc $tree_name if $tree_name =~ m{\A~commit/};
   my $atree= $cache->{$tree_name};
   # A revert can restore the same tree with a different distribution mtime.
   my $revision= $current_tree && ($object->isa('Git::Raw::Reference')? $object->target : $object)->id;
   if ($atree && (!$current_tree || ($atree->{_server_revision} // '') ne $revision)) {
      delete $cache->{$tree_name};
      $atree= undef;
   }
   if (!$atree && $current_tree) {
      # Anonymous clients must not see or change the working directory and index
      $atree= $c->cpan_repo->get_archive_tree($object, use_workdir => 0);
      if ($atree) {
         # reconstruct actual name for ArchiveTree->name attribute
         (my $name= $tree_name) =~ s{^~[^/]+/}{};
         $name =~ tr{~}{/};
         $atree->name($name);
         $c->_restrict_upstream($atree);
         $atree->{_server_revision}= $revision;
         $cache->{$tree_name}= $atree;
         $c->_trim_tree_cache($cache);
      }
   }
   $atree->{_server_cache_used}= ++$cache_clock if $atree;
   return $atree;
}

# Remove the least recently used trees until the cache is within tree_cache_limit.  This only
# runs when a tree is added, and the cache is small, so a linear scan is cheap compared to
# loading the tree.  The tree just added has no use time yet, so it is never chosen.
sub _trim_tree_cache($c, $cache) {
   my $limit= $c->tree_cache_limit or return;
   while (keys %$cache > $limit) {
      my ($oldest, $oldest_used);
      while (my ($k, $v)= each %$cache) {
         my $used= $v->{_server_cache_used} // $cache_clock+1;
         ($oldest, $oldest_used)= ($k, $used) if !defined $oldest || $used < $oldest_used;
      }
      delete $cache->{$oldest};
   }
}

sub tree_name($c) {
   my $n= $c->stash('tree_name');
   return $n if defined $n;
   # back-compat: check "branch_name"
   $n= $c->stash('branch_name');
   return "~branch/".($n =~ tr{/}{~}r) if $n;
   return undef;
}

sub tree_cache($c) {
   # back-compat: check "branch_cache"
   $c->stash->{tree_cache} //= $c->stash->{branch_cache} // do {
      warn "no tree_cache or branch_cache, creating temporary";
      $c->_new_cache($c->tree_cache_limit)
   }
}

# The default limit when serving tags or commits.  With only branches there is no limit.
our $tree_cache_limit //= 20;
sub _default_tree_cache_limit($class, $serve_tags, $serve_commits) {
   $serve_tags || $serve_commits? $tree_cache_limit : 0
}
sub tree_cache_limit($c) {
   $c->stash('tree_cache_limit') // $c->_default_tree_cache_limit($c->serve_tags, $c->serve_commits)
}
sub branch_head_only($c) { !$c->serve_tags && !$c->serve_commits }
sub serve_tags($c) { $c->stash('serve_tags') }
sub serve_commits($c) { $c->stash('serve_commits') }
sub _served_kinds($c) { { tag => $c->serve_tags, commit => $c->serve_commits } }
sub index_branches($c) { $c->stash('index_branches') }
sub browse_dists($c) { $c->stash('browse_dists') }
sub module_index_max_rows($c) { $c->stash('module_index_max_rows') // 5000 }

sub _share_dir {
   state $dir= do {
      my $relative= path(__FILE__)->sibling('..', '..', '..', 'share');
      -f $relative->child('archive_tree_index.html.ep')? $relative->realpath
         : path(File::ShareDir::dist_dir('CPAN-InGit'));
   };
   return $dir;
}

# Called as a class method by mount, so the limit is passed rather than read from the stash
sub _new_cache($class, $limit) {
   # the 'recent_limit' feature was added in 0.20, but 0.25 has important bug fixes
   state $have_tree_rb_xs= eval 'use Tree::RB::XS 0.25; 1';
   my %hash;
   tie %hash, 'Tree::RB::XS',
         track_recent => 1,
         lookup_updates_recent => 1,
         recent_limit => $limit
      if $have_tree_rb_xs && $limit > 0;
   \%hash;
}


sub mount($class, $base_route, $cpan_repo, %options) {
   my $atree= $options{archive_tree};
   my $app= delete $options{app};
   # branch_head_only (now the default) is kept for compatibility, and overrides the others
   if (delete $options{branch_head_only}) {
      $options{serve_tags}= $options{serve_commits}= 0;
   }
   my %serve= ( tag => !!$options{serve_tags}, commit => !!$options{serve_commits} );
   # Single-tree mounts also cache any configured import source branches.
   $options{tree_cache_limit} //= $class->_default_tree_cache_limit(@serve{qw( tag commit )});
   $options{branch_cache} //= $class->_new_cache($options{tree_cache_limit})
      unless defined $options{tree_cache};
   # This function could be called multiple times to mount various repos at different paths,
   # so each instance needs a different route namespace.
   # The route_ns is added as a stash attribute and used by actions when generating URLs.
   my $route_ns= 'cpan_ingit_'.++$base_route->root->{_cpan_ingit_mount_count};
   # Create or open the cache of unpacked distributions before workers fork
   $cpan_repo->dist_cache_repo if $options{browse_dists};
   my $configured_route= $base_route->to(
      namespace => '',
      controller => $class,
      cpan_ingit_route_ns => $route_ns,
      cpan_repo => $cpan_repo,
      %options
   );
   # Register static before the catch-all branch index, and serve only the captured path
   # so static lookup does not depend on how deeply the application is mounted.
   my $static= Mojolicious::Static->new(paths => [$class->_share_dir->child('public')->to_string]);
   $configured_route->get('/~static/*asset')->to(cb => sub($c) {
      local $c->stash->{path}= $c->stash('asset');
      $static->dispatch($c) || $c->reply->not_found;
   })->name("$route_ns.assets");
   # If serving all branches, capture the branch from however many path components match,
   # then differentiate the tree route from the base route.
   my $tree_route= $configured_route;
   if ($atree) {
      croak "Not an ArchiveTree"
         unless blessed($atree) && $atree->can('get_path');
      # A mirror's autofetch would write files chosen by clients into the working directory
      croak "Can't serve an ArchiveTree which uses the working directory; use get_archive_tree(\$name, use_workdir => 0)"
         if $atree->use_workdir;
      $class->_restrict_upstream($atree);
   } else {
      $configured_route->get('/')->to(action => 'serve_repo_index');
      $app or croak 'Multi-tree mounts require the app => $app option';
      $class->_install_tree_rewrite($app, $base_route, $cpan_repo, \%serve);
      $tree_route= $configured_route->any('/*tree_name',
         [tree_name => do {
            my $kinds= join '|', 'branch', grep $serve{$_}, qw( tag commit );
            qr{~(?:$kinds)/[^/]+}
         } ]);
   }
   $tree_route->get('/modules/02packages.details', [ format => ['txt','txt.gz'] ])
      ->to(action => 'serve_package_details');
   $tree_route->get('/authors/id/*author_path')->to(action => 'serve_author_file')->name("$route_ns.authors");
   $tree_route->get('/modules/')->to(action => 'serve_module_list')->name("$route_ns.modules");
   $tree_route->get('/', [ format => 0 ])
      ->to(action => 'serve_index')->name("$route_ns.index");
}

# The most '/'-separated components of a friendly branch or tag name
our $max_friendly_name_parts //= 16;

# Resolve friendly paths before Mojo computes its routing-cache key. Stop at
# this app's routes even when the app is embedded in another application.
sub _install_tree_rewrite($class, $app, $base_route, $repo, $serve) {
   my @patterns;
   for (my $route= $base_route; ; $route= $route->parent) {
      croak 'Mount route does not belong to app' unless $route;
      last if refaddr($route) == refaddr($app->routes);
      unshift @patterns, $route->pattern;
   }
   $app->hook(before_routes => sub($c) {
      my $original= $c->stash->{path} // $c->req->url->path->to_route;
      $original= "/$original" unless $original =~ m{^/};
      my $remaining= $original;
      for my $pattern (@patterns) {
         return unless $pattern->match_partial(\$remaining, 0);
      }
      return if $remaining eq '' || $remaining eq '/' || $remaining =~ m{^/~};
      my $prefix= substr($original, 0, length($original)-length($remaining));
      my @parts;
      # Each component tried costs Git lookups, so a URL with thousands of components would be
      # expensive.  Names of branches and tags have far fewer.
      while (@parts < $max_friendly_name_parts && $remaining =~ m{\G/([^/]+)}gc) {
         push @parts, $1;
         my $name= join '/', @parts;
         my $canonical;
         if (eval { Git::Raw::Branch->lookup($repo->git_repo, $name, 1) }) {
            $canonical= '~branch/'.join('~',@parts);
         }
         elsif ($serve->{tag} && eval { Git::Raw::Reference->lookup("refs/tags/$name", $repo->git_repo) }) {
            $canonical= '~tag/'.join('~',@parts);
         }
         elsif ($serve->{commit} && @parts == 1 && $name =~ /\A[0-9a-fA-F]{6,40}\z/
               && (my $commit= eval { Git::Raw::Commit->lookup($repo->git_repo, $name) })
         ) {
            $canonical= '~commit/'.$commit->id;
         }
         # HEAD is a friendly alias for the branch checked out, or for a detached commit
         elsif ($name eq 'HEAD') {
            my $git= $repo->git_repo;
            my $head= eval { $git->is_head_detached? undef : $git->head };
            if ($head && $head->is_branch) {
               $canonical= '~branch/'.($head->shorthand =~ tr{/}{~}r);
            } elsif ($serve->{commit} && (my $commit= eval { $git->head->peel('commit') })) {
               $canonical= '~commit/'.$commit->id;
            }
         }
         next unless $canonical;
         $c->stash->{path}= "$prefix/$canonical".substr($remaining, pos($remaining));
         last;
      }
   });
}


sub serve_repo_index($c) {
   my @branches;
   my $index_branches= $c->index_branches // 0;
   if ($index_branches) {
      # includes branches which so far exist only on a remote
      for my $name ($c->cpan_repo->branch_names) {
         my $branch= eval { $c->cpan_repo->lookup_branch($name) } or next;
         my $tree= $branch->peel('tree');
         next unless $tree->entry_bypath('cpan_ingit.json')
            && $tree->entry_bypath('modules/02packages.details.txt');
         push @branches, { name => $name, url => $c->_branch_index_url($name) };
      }
   }
   $c->render(inline => $c->_share_dir->child('repo_index.html.ep')->slurp('UTF-8'), handler => 'ep', format => 'html',
      index_branches => $index_branches, branches => \@branches);
}


sub _branch_selector($c, $name) { '~branch/'.($name =~ tr{/}{~}r) }

sub _branch_index_url($c, $name) {
   my $route_ns= $c->stash('cpan_ingit_route_ns');
   return $c->url_for("$route_ns.index", tree_name => $c->_branch_selector($name))->path->trailing_slash(1);
}

sub _module_index($c, $atree, $as_source=0) {
   # Source comparisons use the Git index snapshot and do not trigger mirror autofetch.
   my $blob;
   if ($as_source) {
      my $entry= $atree->tree->entry_bypath('modules/02packages.details.txt');
      $blob= $entry->object if $entry;
   } else {
      $blob= $atree->package_details_blob;
   }
   return undef unless $blob && $blob->is_blob;
   my $cache_key= $as_source? '_server_source_index' : '_server_module_index';
   my $index= $atree->{$cache_key};
   unless ($index && $index->{blob_id} eq $blob->id) {
      my ($headers, $body)= split /\r?\n\r?\n/, $blob->content, 2;
      my ($updated)= ($headers // '') =~ /^Last-Updated:[ \t]*([^\r\n]*)/m;
      my @rows;
      for my $line (split /\r?\n/, $body // '') {
         next unless $line =~ /^(\S+)\s+(\S+)\s+(\S+)\s*$/;
         push @rows, { name => $1, version => $2, path => $3, text => $line };
      }
      $index= $atree->{$cache_key}= { blob_id => $blob->id, updated => $updated };
      if ($as_source) {
         # in the format of ArchiveTree->package_details
         $index->{by_module}= { map +( $_->{name} => [ $_->{name}, ($_->{version} eq 'undef'? undef : $_->{version}), $_->{path} ] ), @rows };
      } else {
         $index->{rows}= [ sort { $a->{name} cmp $b->{name} } @rows ];
      }
   }
   return $index;
}

sub _import_sources($c) {
   my %seen;
   my @sources;
   for my $name (@{ $c->archive_tree->default_import_sources // [] }) {
      next if $seen{$name}++;
      my $tree= $c->_archive_tree_for($c->_branch_selector($name)) // next;
      push @sources, { name => $name, tree => $tree };
   }
   return \@sources;
}

# Add source_version to each row whose module is provided by an import source, and review_url
# where ArchiveTree->find_upgrades says the source has a newer distribution for that module.
# The sources are snapshots of the committed indexes, so nothing is fetched.
sub _with_source_versions($c, $rows, $sources, $authors_url) {
   my $atree= $c->archive_tree;
   my @snapshots= map +{ name => $_->{name}, by_module => $_->{index}{by_module} }, grep $_->{index}, @$sources;
   my %seen;
   # Review links lead to the comparison, which only exists when browsing distributions
   my $upgrades= !$c->browse_dists? []
      : $atree->find_upgrades(sources => \@snapshots, dists => [ grep !$seen{$_}++, map $_->{path}, @$rows ]);
   my %review;  # { $author_path }{ $module } => upgrade
   for my $dist (@$upgrades) {
      for my $up (@{ $dist->{upgrades} }) {
         $review{$dist->{author_path}}{$_}= $up for keys %{ $up->{modules} };
      }
   }
   return map {
      my $row= $_;
      if (my $found= $atree->find_module_source($row->{name}, sources => \@snapshots)) {
         $row= { %$row, source_version => $found->{version} // 'undef' };
         if (my $up= $review{$row->{path}}{$row->{name}}) {
            my $url= _author_url($authors_url, "$row->{path}/~diff");
            $row->{review_url}= $url->query(to => $up->{author_path}, to_source => $up->{source})->to_string;
         }
      }
      $row;
   } @$rows;
}

sub _module_page($c, $index, $sources) {
   my $filter= $c->param('filter') // '';
   my $needle= lc $filter;
   my @matches= grep index(lc $_->{text}, $needle) >= 0, $index->{rows}->@*;
   my ($after, $before)= map $c->param($_), qw(after before);
   my ($start, $end)= (0, scalar @matches);
   my $max= $c->module_index_max_rows;
   if (defined $before) {
      --$end while $end && $matches[$end-1]{name} ge $before;
      $start= $end > $max? $end-$max : 0;
   } else {
      ++$start while $start < $end && defined $after && $matches[$start]{name} le $after;
      $end= $start+$max if $end > $start+$max;
   }
   my @rows= @matches[$start .. $end-1];
   if (@$sources) {
      $_->{index}= $c->_module_index($_->{tree}, 1) for @$sources;
      my $route_ns= $c->stash('cpan_ingit_route_ns');
      my $authors= $c->url_for("$route_ns.authors", author_path => '');
      @rows= $c->_with_source_versions(\@rows, $sources, $authors);
   }
   return {
      modules => \@rows,
      filter => $filter,
      tree => $c->archive_tree->tree->id,
      complete => $start == 0 && $end == @matches? JSON::PP::true : JSON::PP::false,
      next_after => @rows && $end < @matches? $rows[-1]{name} : undef,
      previous_before => @rows && $start > 0? $rows[0]{name} : undef,
   };
}

sub serve_module_list($c) { $c->_catch_download_limit(\&_serve_module_list) }
sub _serve_module_list($c) {
   return undef unless $c->check_tree_exists;
   return $c->render(status => 400, json => { error => 'Supply only one of after and before' })
      if defined $c->param('after') && defined $c->param('before');
   my $atree= $c->archive_tree;
   my $blob= $atree->package_details_blob;
   return $c->render(status => 404, json => { error => 'No package index in this tree' })
      unless $blob && $blob->is_blob;
   my $sources= $c->_import_sources;
   return if $c->_fresh($c->_page_etag(json => $blob->id,
      map +($_->{name}, $_->{tree}->tree->id), @$sources));
   my $index= $c->_module_index($atree)
      or return $c->render(status => 404, json => { error => 'No package index in this tree' });
   $c->render(json => $c->_module_page($index, $sources));
}

sub serve_index($c) { $c->_catch_download_limit(\&_serve_index) }
sub _serve_index($c) {
   return undef unless $c->check_tree_exists;
   my $atree= $c->archive_tree;
   my $blob= $atree->package_details_blob;
   return $c->_render_text(404, 'No package index in this tree') unless $blob && $blob->is_blob;
   my ($commit, $is_branch)= $c->_tree_commit($atree, $c->tree_name? $c->_tree_object($c->cpan_repo, $c->tree_name) : undef);
   my $sources= $c->_import_sources;
   my @source_commits= map scalar $c->_tree_commit($_->{tree}), @$sources;
   # Everything shown on the page is determined by these, so a client with the page can
   # revalidate it without the work of building it
   return if $c->_fresh($c->_page_etag(html => $blob->id, $atree->tree->id,
      ($commit? ($commit->id, $is_branch? 1 : 0) : ()),
      (map +($_->{name}, $_->{tree}->tree->id), @$sources), map $_ && $_->id, @source_commits));
   my $index= $c->_module_index($atree)
      or return $c->_render_text(404, 'No package index in this tree');
   # The page of a branch links to the branch, and anything else links to its commit
   my $web_url= !$commit? undef
      : $is_branch && length($atree->branch_web_url // '')? $atree->branch_web_url
      : $atree->commit_web_url($commit->id);
   my $route_ns= $c->stash('cpan_ingit_route_ns');
   my $module_page= $c->_module_page($index, $sources);
   for my $i (0..$#$sources) {
      my $source= $sources->[$i];
      my $url= $c->tree_name? $c->_branch_index_url($source->{name}) : $source->{tree}->canonical_url;
      $source->{url}= $url if defined $url && "$url" =~ m{\A(?:/(?!/)|https?://)}i;
      my $source_commit= $source_commits[$i];
      $source->{commit_date}= _date_view($source_commit->time) if $source_commit;
      $source->{index_updated}= _date_view(($source->{index} // {})->{updated});
   }
   my ($summary, $author)= !$commit? () : map { utf8::decode(my $s= $_ // ''); $s }
      $commit->summary, $commit->author->name;
   $c->render(inline => $c->_share_dir->child('archive_tree_index.html.ep')->slurp('UTF-8'), handler => 'ep', format => 'html',
      module_page => $module_page, index_updated => _date_view($index->{updated}), sources => $sources,
      commit_summary => $summary, commit_author => $author,
      commit_id => $commit? substr($commit->id, 0, 8) : undef,
      commit_url => ($web_url // '') =~ m{\A(https?://.*)\z}is? $1 : undef,
      show_source_versions => !!@{ $atree->default_import_sources // [] },
      browse_dists => !!$c->browse_dists,
      commit_date => $commit? _date_view($commit->time) : undef,
      tree_label => $atree->name,
      json_url => $c->url_for("$route_ns.modules")->path->trailing_slash(1),
      script_url => $c->url_for("$route_ns.assets", asset => 'archive_tree_index.js'),
      cve_script_url => $c->url_for("$route_ns.assets", asset => 'cpan_cves.js'),
      authors_url => $c->url_for("$route_ns.authors", author_path => ''));
}

# The commit which a tree was loaded from, if it can be determined.  In list context, also
# returns whether it was loaded from a branch.  $selected is the object the request asked for.
sub _tree_commit($c, $atree, $selected=undef) {
   my $is_branch;
   my $commit= eval {
      my $origin= $selected // $atree->branch;
      (undef, $origin)= $c->cpan_repo->lookup_tree($atree->name) unless $origin;
      $is_branch= $origin && $origin->isa('Git::Raw::Reference')
         && ($origin->is_branch || $origin->is_remote);
      $origin= $origin->target while $origin && $origin->isa('Git::Raw::Tag');
      !$origin? undef : $origin->isa('Git::Raw::Commit')? $origin : $origin->peel('commit');
   };
   return wantarray? ($commit, $commit && $is_branch) : $commit;
}

# Describe a date for the page header: { short => 'Mon. Jan 05', iso => '2026-01-05 10:20:30' }
# where the short form names the year instead of the weekday for dates more than about 6 months
# from now.  The date is an epoch number or the text of a date as found in the header of
# 02packages.  Returns { text => $date } for text that isn't a date, and undef for no date.
sub _date_view($date) {
   return undef unless defined $date && length $date;
   my $epoch= $date =~ /\A\d+\z/? $date : Mojo::Date->new($date)->epoch;
   return { text => $date } unless defined $epoch;
   my $t= gmtime($epoch);
   return {
      short    => $t->strftime(abs(time - $epoch) > 183*86400? '%Y %b %d' : '%a. %b %d'),
      iso      => $t->strftime('%Y-%m-%d %H:%M:%S'),
      datetime => $t->strftime('%Y-%m-%dT%H:%M:%SZ'),
   };
}

sub _author_url($base, $path) {
   my $url= $base->clone;
   push $url->path->parts->@*, split m{/}, $path;
   $url->path->trailing_slash($path =~ m{/\z}? 1 : 0);
   return $url;
}

# Split an author path at an archive filename followed by a slash.  Return the archive path
# and the path within the distribution (which may be empty)
sub _split_dist_member_path($path) {
   my @parts= split m{/}, $path, -1;
   for my $i (0 .. $#parts-1) {
      next unless CPAN::InGit::DistTree->parse_filename($parts[$i]);
      return (join('/', @parts[0..$i]), join('/', @parts[$i+1..$#parts]));
   }
   return;
}

# Returns (author, release_name) if the author path is a release which should exist on public CPAN
sub _public_release($archive) {
   my ($author, $file)= $archive =~ m{\A[A-Z]/[A-Z]{2}/([A-Z][A-Z0-9]*)/([^/]+)\z}
      or return;
   my ($release)= CPAN::InGit::DistTree->parse_filename($file);
   return defined $release && $author ne 'LOCAL'? ($author, $release) : ();
}

sub _metacpan_url($archive, $suffix='') {
   my ($author, $release)= _public_release($archive) or return undef;
   return 'https://metacpan.org/release/'.url_escape($author).'/'.url_escape($release).$suffix;
}

# Find a distribution in the current tree, or if $source_name is given, in that import source.
# A public release is identical everywhere, so it may come from any tree that has it.
sub _find_dist($c, $archive, $source_name=undef) {
   my @trees= ($c->archive_tree);
   if (defined $source_name) {
      my $sources= $c->_import_sources;
      my ($source)= grep $_->{name} eq $source_name, @$sources
         or return undef;
      @trees= _public_release($archive)? ($source->{tree}, @trees, map $_->{tree}, @$sources)
            : ($source->{tree});
   }
   my %seen;
   for my $tree (@trees) {
      next if $seen{refaddr($tree)}++;
      my $dist= eval {
         local $Archive::Tar::WARN= 0;
         # A mirror may download the dist into the cache, but only if it is allowed to fetch
         $tree->get_dist($archive, fetch => ($tree->can('autofetch') && $tree->autofetch));
      };
      die $@ if blessed($@) && $@->isa('CPAN::InGit::DownloadLimit');
      $c->log->warn("Could not read $archive in ".$tree->name.": $@") if $@;
      return $dist if $dist;
   }
   return undef;
}

sub _render_dist_bytes($c, $bytes) {
   $c->res->headers->header('X-Content-Type-Options' => 'nosniff');
   if (index($bytes, "\0") >= 0) {
      $c->res->headers->content_disposition('attachment');
      $c->res->headers->content_type('application/octet-stream');
      return $c->render(data => $bytes);
   }
   return $c->render(data => $bytes, format => 'txt');
}


sub serve_dist_member($c, $archive, $member) {
   $member =~ s{/\z}{};
   return $c->reply->not_found if _is_unsafe_path("$archive/$member");
   my $source= $c->param('source');
   return $c->reply->not_found
      if defined $source && !grep $_->{name} eq $source, @{ $c->_import_sources };
   return $c->serve_dist_diff($archive) if $member eq '~diff';

   my $dist= $c->_find_dist($archive, $source);
   if ($dist && $member eq '~changes') {
      my ($name, $blob)= $dist->changes_file;
      return $c->_render_dist_bytes($blob->content) if $blob;
   }
   elsif ($dist && $member eq '~meta') {
      $c->res->headers->header('X-CPAN-InGit-Meta-Source' => $dist->meta_source);
      return $c->render(json => $dist->meta->as_struct({ version => 2 }));
   }
   elsif ($dist && $member !~ /\A~/) {
      my $ent= $dist->get_path($member);
      return $c->_render_dist_directory($dist, $member, $source)
         if $ent && $ent->[0]->is_tree;
      # for a symlink, this shows the path it links to
      return $c->_render_dist_bytes($ent->[0]->content)
         if $ent;
   }

   if ($member eq '~changes' || (!$dist && $member !~ /\A~/)) {
      my $path= join '/', map url_escape($_), split m{/}, $member;
      my $url= _metacpan_url($archive, $member eq '~changes'? '/changes'
                                     : '/source'.(length($path)? "/$path" : ''));
      return $c->redirect_to($url) if $url;
   }
   return $c->_render_text(404, 'No such path in distribution');
}

sub _render_dist_directory($c, $dist, $member, $source) {
   my $route_ns= $c->stash('cpan_ingit_route_ns');
   my $plain_base= $c->url_for("$route_ns.authors", author_path => '');
   my $base= $plain_base->clone;
   $base->query(source => $source) if defined $source;
   my $archive= $dist->author_path;
   my $prefix= length($member)? "$archive/$member" : $archive;
   my $entries= $dist->list_dir($member);
   my @links= map {
      my $name= $entries->{$_}[0]->is_tree? "$_/" : $_;
      { name => $name, url => _author_url($base, "$prefix/$name") }
   } sort keys %$entries;
   my $parent= length($member)? _author_url($base, $prefix =~ s{[^/]+\z}{}r) : undef;
   my @views;
   if (!length $member) {
      push @views, { name => 'Change log', url => _author_url($base, "$archive/~changes") }
         if $dist->changes_file || _public_release($archive);
      push @views, { name => 'Metadata', url => _author_url($base, "$archive/~meta") };
      push @views, { name => 'Download', url => _author_url($plain_base, $archive) }
         unless $dist->storage eq 'upstream';
   }
   $c->render(inline => $c->_share_dir->child('dist_directory.html.ep')->slurp('UTF-8'),
      handler => 'ep', format => 'html', title => $prefix, links => \@links, parent => $parent,
      views => \@views);
}


sub serve_dist_diff($c, $archive) {
   my $to= $c->param('to');
   return $c->_render_text(400, "Parameter 'to' must be the author path of a distribution")
      unless defined $to && !_is_unsafe_path($to) && CPAN::InGit::DistTree->parse_filename($to);
   my ($source, $to_source)= map $c->param($_), qw( source to_source );
   return $c->reply->not_found
      if defined $to_source && !grep $_->{name} eq $to_source, @{ $c->_import_sources };
   my $from_dist= $c->_find_dist($archive, $source);
   my $to_dist= $c->_find_dist($to, $to_source);
   unless ($from_dist && $to_dist) {
      my $as= $c->param('as') // 'html';
      my $url= $as eq 'html'? _metacpan_url($to, '/changes') : undef;
      return $c->redirect_to($url) if $url;
      return $c->_render_text(404, 'Distribution not available: '.($from_dist? $to : $archive));
   }
   my $want_patch= ($c->param('patch') // 1)? 1 : 0;
   my $report= $from_dist->compare($to_dist,
      paths => [ grep length, @{ $c->every_param('path') } ],
      patch => $want_patch,
      hide_version_diff => ($c->param('hide_version_diff') // 1)? 1 : 0,
   );
   my $as= $c->param('as') // 'html';
   return $c->render(json => $report) if $as eq 'json';
   if ($as eq 'text') {
      $c->res->headers->header('X-Content-Type-Options' => 'nosniff');
      return $c->render(format => 'txt',
         data => Mojo::Util::encode('UTF-8', CPAN::InGit::DistTree->format_comparison($report, patch => $want_patch)));
   }
   my $route_ns= $c->stash('cpan_ingit_route_ns');
   my $base= $c->url_for("$route_ns.authors", author_path => '');
   my $browse= sub ($path, $src) {
      my $url= _author_url($base, "$path/");
      $url->query(source => $src) if defined $src;
      $url;
   };
   my $self_url= $c->req->url->clone;
   $c->render(inline => $c->_share_dir->child('dist_diff.html.ep')->slurp('UTF-8'),
      handler => 'ep', format => 'html', report => $report,
      from_url => $browse->($archive, $source), to_url => $browse->($to, $to_source),
      text_url => $self_url->clone->query({ as => 'text' }),
      json_url => $self_url->clone->query({ as => 'json' }),
   );
}


sub check_tree_exists($c) {
   unless ($c->archive_tree) {
      $c->_render_text(404, 'Git tree does not exist');
      return undef;
   }
   return 1;
}


sub serve_package_details($c) { $c->_catch_download_limit(\&_serve_package_details) }
sub _serve_package_details($c) {
   return undef unless $c->check_tree_exists;
   my $atree= $c->archive_tree;
   my $blob= $atree->package_details_blob;
   return $c->_render_text(404, 'No package index in this tree') unless $blob && $blob->is_blob;
   $c->respond_to(
      txt      => sub {
         return if $c->_fresh($blob->id);
         $c->render(text => $blob->content);
      },
      'txt.gz' => sub {
         return if $c->_fresh(qq{W/"${\ $blob->id }.gz"});
         # Every CPAN client downloads this, and doesn't revalidate, so keep the compressed
         # copy of the current index of each cached tree
         my $gz= $atree->{_server_packages_gz};
         $gz= $atree->{_server_packages_gz}= [ $blob->id, _gzip($blob->content) ]
            unless $gz && $gz->[0] eq $blob->id;
         $c->_attachment('02packages.details.txt.gz');
         $c->render(data => ${ $gz->[1] });
      },
   );
}


sub serve_author_file($c) { $c->_catch_download_limit(\&_serve_author_file) }
sub _serve_author_file($c) {
   return undef unless $c->check_tree_exists;
   my $author_path= $c->stash->{author_path};
   # cpanm adds extra '/' when the path name doesn't match the expected A/AU/AUTHOR format
   $author_path =~ s,//+,/,g;
   # Paths are resolved within the Git tree, but a mirror can fetch a missing file from upstream
   return $c->reply->not_found if _is_unsafe_path($author_path);
   my $dist_path= $author_path;
   $dist_path .= '/' if $c->req->url->path->trailing_slash && $dist_path !~ m{/\z};
   if (my @dist= _split_dist_member_path($dist_path)) {
      return $c->browse_dists? $c->serve_dist_member(@dist)
         : $c->_render_text(404, 'Browsing distributions is not enabled');
   }
   my $path= "authors/id/$author_path";
   my ($basename)= ($path =~ m,([^/]+)\z,);
   # Does the exact file exist?
   my $ent= $c->archive_tree->get_path($path);
   $c->log->debug("Path $path is ".($ent? ($ent->[0]->is_blob? 'blob ':'tree ').$ent->[0]->id : '<undef>'));
   if ($ent) {
      if ($ent->[0]->is_blob) {
         return if $c->_fresh($ent->[0]->id, 1);
         $c->_attachment($basename);
         $c->render(data => $ent->[0]->content);
      } else {
         $c->_render_text(403, 'not a file');
      }
   }
   elsif (my $dir= $c->archive_tree->_unpacked_dist_dir($author_path)) {
      # The archive is generated reproducibly from the tree of the unpacked distribution
      my $mtime= $c->archive_tree->_dist_mtime($author_path, $dir);
      return if $c->_fresh($c->_page_etag(distfile => $dir->id, $mtime, $Archive::Tar::VERSION), 1);
      my $archive= $c->archive_tree->get_distfile($author_path);
      $c->_attachment($basename);
      $c->render(data => $$archive);
   }
   elsif ($path =~ /(.*?)\.gz\z/
      && ($ent= $c->archive_tree->get_path($1)) && $ent->[0]->is_blob
   ) {
      $c->log->debug("Path $1 is ".$ent->[0]->id.', will gzip it');
      return if $c->_fresh(qq{W/"${\ $ent->[0]->id }.gz"}, 1);
      $c->render_gzipped($ent->[0]->content, $basename);
   }
   else {
      $c->_render_text(404, 'No such path in branch');
   }
}

# Headers for downloading a file named $filename.  The name comes from the request, so it is
# quoted safely: an ASCII fallback, plus the exact name in RFC 6266 form if it differs.  Nothing
# is served with a type a browser would render.
my %download_type= ( gz => 'application/gzip', tgz => 'application/gzip', zip => 'application/zip',
   bz2 => 'application/x-bzip2', xz => 'application/x-xz' );
sub _attachment($c, $filename) {
   my $h= $c->res->headers;
   my ($ext)= $filename =~ /\.([^.]+)\z/;
   $h->content_type($download_type{lc($ext // '')} // 'application/octet-stream');
   $h->header('X-Content-Type-Options' => 'nosniff');
   (my $ascii= $filename) =~ s/[^\w.+~@,=-]/_/ag;
   my $disposition= qq{attachment; filename="$ascii"};
   if ($ascii ne $filename) {
      utf8::encode(my $bytes= $filename);
      $disposition .= "; filename*=UTF-8''".url_escape($bytes);
   }
   $h->content_disposition($disposition);
}

# Set the ETag and Cache-Control of the response, and if the client already has this version,
# respond with 304 and return true.  ETags come from the Git objects a response is built from,
# so revalidating costs only the lookups needed to find them.  Content which can't change is
# marked immutable when it is part of a specific commit.
sub _fresh($c, $etag, $immutable= 0) {
   $c->res->headers->cache_control(
      $immutable && ($c->tree_name // '') =~ m{\A~commit/}? 'max-age=31536000, immutable' : 'no-cache');
   return 0 unless $c->is_fresh(etag => $etag);
   $c->rendered(304);
   return 1;
}

# A weak ETag for a generated response: a hash of its inputs, the settings of the mount which
# affect it, the request's query, and the code and templates which generate it
sub _page_etag($c, @parts) {
   state $templates= sha1_hex(map $c->_share_dir->child($_)->slurp, qw( archive_tree_index.html.ep ));
   return 'W/"'.sha1_hex(join "\0", map $_ // '', @parts, $templates, $CPAN::InGit::VERSION,
      $c->tree_name, $c->browse_dists? 1 : 0, $c->module_index_max_rows,
      $c->req->url->query->to_string).'"';
}

# Run an action, and if it needed to download beyond the download_limit of the CPAN::InGit
# object (cpangit-server --max-cache-size), respond 503 instead of failing
sub _catch_download_limit($c, $action) {
   my $ok= eval { $action->($c); 1 };
   return 1 if $ok;
   my $err= $@;
   die $err unless blessed($err) && $err->isa('CPAN::InGit::DownloadLimit');
   $c->log->warn("$err");
   return $c->_render_text(503, "$err");
}

# Messages may contain parts of the request, so they must not be interpreted as HTML
sub _render_text($c, $status, $text) {
   $c->res->headers->header('X-Content-Type-Options' => 'nosniff');
   $c->render(status => $status, text => $text, format => 'txt');
}

# Compress reproducibly (no timestamp), so the same input gives the same bytes and ETag
sub _gzip($data) {
   gzip \$data => \my $gzipped, Time => 0, Minimal => 1
     or croak "gzip failed: $GzipError";
   return \$gzipped;
}


sub render_gzipped($c, $data, $filename='') {
   my $gzipped= ${ _gzip($data) };
   if (length $filename) {
      $c->_attachment($filename);
   } else {
      $c->res->headers->content_type('application/gzip');
   }
   return $c->render(data => $gzipped);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

CPAN::InGit::Server - A Mojolicious::Controller that serves the ArchiveTrees from a git repo

=head1 DESCRIPTION

This controller serves paths that can be used directly as a CPAN Mirror by tools like 'cpanm'.
By default, it serves all branches, but you can also configure it to serve only a single branch.
It serves content directly from the Git repo and does not need a working directory checked out.

Each tree also has an index page for people, where the modules of the branch can be searched,
compared with the versions available from the branch's import source, and checked for known
CVEs (see L<CPAN::InGit::Advisories>).

=for html <p><img src="https://raw.githubusercontent.com/nrdvana/perl-CPAN-InGit/main/screenshot.png"
  alt="Module index of a branch, with a release highlighted as affected by a CVE"
  style="max-width:100%"></p>

=head1 ATTRIBUTES

=head2 cpan_repo

Reference to the CPAN::InGit object from which files will be served

=head2 archive_tree

Reference to an L<ArchvieTree|CPAN::InGit::ArchvieTree> object.  If set, the controller
will serve only the tree of this branch from whatever path it was rooted at.  If not set,
this attribute will be lazy-built from attribute C<tree_name> and cached in C<tree_cache>.
The lazy-building of this attribute may return C<undef>, and should be checked I<before>
dispatching to an action.

=head2 tree_name

Explicit selector containing two path components: C<~branch/feature~demo>,
C<~tag/v1.0>, or C<~commit/OBJECT_ID>. Slashes in ref names are encoded as C<~>.

=head2 tree_cache

A hashref storing a cache of ArchiveTree objects, keyed by L</tree_name>.  This needs to be
supplied in the stash if you are loading branches by name at runtime, or else it will be
creating an ArchiveTree object on every request.  L</mount> creates one if you don't supply it.
Any hashref works; the time each tree was last used is recorded on the ArchiveTree itself.

=head2 tree_cache_limit

The maximum number of trees to keep in L</tree_cache>.  When adding a tree would exceed it,
the least recently used trees are removed.  C<0> means no limit.  Each tree holds its parsed
package index, which for a full CPAN mirror is around 15MB.

When only branches are served (the default), there is no limit by default: the cache holds at
most one tree per branch (a branch's new tree replaces its old one), and a smaller limit would
only let clients make the server reload trees by requesting more branches than fit.  Set a
limit if you have many branches which are large mirrors.

When L</serve_tags> or L</serve_commits> is enabled, the default is
C<$CPAN::InGit::Server::tree_cache_limit>, which is 20, because otherwise any client could fill
the server's memory by requesting many different trees.

=head2 serve_tags

If true, serve the trees of tags as well as branches (C</~tag/NAME/> and friendly names that
match a tag).  Disabled by default.

Each distinct tree served is loaded into L</tree_cache>, along with its parsed package index
(around 15MB for a mirror of all of CPAN), and any client can request any of them.  When clients
request more distinct trees than L</tree_cache_limit>, they evict each other, so that every
request loads and parses a package index again, and a mirror whose package index is older than
its C<package_details_max_age> may download a new one from upstream each time.
Tags are usually few, but every tag of the repository can be requested.

=head2 serve_commits

If true, serve the tree of any commit by its ID (C</~commit/SHA1/>, and friendly names that are
an abbreviated commit ID).  Disabled by default.

Each distinct tree served is loaded into L</tree_cache>, along with its parsed package index
(around 15MB for a mirror of all of CPAN), and any client can request any of them.  When clients
request more distinct trees than L</tree_cache_limit>, they evict each other, so that every
request loads and parses a package index again, and a mirror whose package index is older than
its C<package_details_max_age> may download a new one from upstream each time.
Every commit in the history of the repository can be requested, so this makes it easy for a
client to keep the cache full of trees nobody else uses.  Prefer C<serve_tags> to publish fixed
versions of a branch.

=head2 branch_head_only

Deprecated; this is now the default.  If true, it overrides L</serve_tags> and
L</serve_commits>, serving only the current heads of branches.

=head2 index_branches

If true, list the available local CPAN archive branches on the repository index.
Disabled by default; only applies when serving multiple trees.

=head2 browse_dists

If true, serve the L</Distribution Contents> routes, which browse the files of a distribution
and compare two distributions, and link to them from the index.  Disabled by default, because
the first request for each distribution unpacks it into L<CPAN::InGit/dist_cache_repo>, which
lets any client spend the server's disk space and CPU time.

=head2 module_index_max_rows

Set this to the maximum number of rows to return from the JSON endpoint that searches modules,
used by the per-tree index page.  The default is 5000.

=head1 METHODS

=head2 serve_repo_index

Serve the repository landing page.  Local branches containing CPAN configuration
and a package index are listed only when C<index_branches> is enabled in the stash.

=head2 serve_index

Serve an HTML index for a CPAN tree, including its commit date, package index date,
and the first 5000 matching modules.  When import sources are configured, show
the newest version of each module in their committed package indexes, and where a
source has a newer distribution for the module (as decided by
L<CPAN::InGit::ArchiveTree/find_upgrades>, the same rule C<cpangit-audit> uses) link
the version to a L<comparison|/serve_dist_diff> of the two distributions (when
C<browse_dists> is enabled).
In single-tree mounts, source branches
with a canonical web URL link to that URL.

=head2 serve_module_list

Serve C<modules/> as JSON.  C<filter> is a case-insensitive literal substring matched
against the entire original 02packages row (module, version, and distribution path).
C<after> and C<before> are exclusive module-name boundaries; supply at most one.
Rows are sorted by module name, with at most L</module_index_max_rows> (default 5000) returned
per request.

The response contains C<modules> (objects with C<name>, C<version>, C<path>, and
C<text>, plus C<source_version>, and C<review_url> when C<browse_dists> is enabled),
the applied C<filter>, the Git C<tree> ID, and C<next_after> and
C<previous_before> cursors (null at either end).  C<complete> is true only when
this response includes every row matching the filter, including rows outside
the requested boundary.  A client may then narrow that filter locally.

=head2 serve_dist_member

Serve a path within a distribution; a directory listing, a file, or one of the special
names C<~changes>, C<~meta>, or C<~diff>.  If the distribution is a public CPAN release
which can't be found (or has no change log), this redirects to the equivalent page of
metacpan.org.

=head2 serve_dist_diff

Compare the distribution named by the URL with another distribution, for reviewing an
upgrade (or downgrade, or local patch).  Query parameters:

=over

=item to

Required.  The author path of the distribution to compare with.

=item source

Optional name of an import source in which to look for the distribution of the URL.

=item to_source

Optional name of an import source in which to look for the C<to> distribution.

=item path

Optional, and may be repeated.  Limit the file comparison to these paths.

=item patch

Set to C<0> to omit the patches from the response.

=item hide_version_diff

Set to C<0> to show the hunks which only change the version number.
See L<CPAN::InGit::DistTree/compare>.

=item as

C<json> returns the structure described in L<CPAN::InGit::DistTree/compare>.
C<text> returns the plain-text rendering of L<CPAN::InGit::DistTree/format_comparison>.
The default is an HTML page.

=back

If either distribution can't be found, this redirects to the change log of the C<to>
distribution on metacpan.org when that is a public release, and otherwise returns 404.

=head2 check_tree_exists

This checks that the L</tree_name> could be successfully resolved to a L</archive_tree>.
It returns true, or sets a 404 error and returns undef, and can be used as C<< ->under(\&check_tree_exists) >>.

=head2 serve_package_details

Serve C<< modules/02packages.details.txt[.gz] >>.

=head2 serve_author_file

Serve all files under C<< authors/id/... >>.  (All files in that path of the git branch are considered public)
This performs automatic creation of .tar.gz files if a directory and matching .meta file exist,
allowing distributions to be unpacked within the git repo, but served as .tar.gz files.
When C<browse_dists> is enabled, a trailing slash after an archive filename browses its
contents, and a path after the slash is handled by L</serve_dist_member>.  Otherwise those
paths are not found.

=head2 render_gzipped

Serve content after gzipping it and setting the content type to C<< application/gzip >>.
The output has no timestamp, so the same content always gives the same bytes.

=head1 ROUTES

=head2 Cpan Mirror Paths

A functioning CPAN mirror requires a file C<< /modules/02packages.details.txt.gz >> which lists
the full contents of the latest version of every module.  That file also lists the author paths
for each module, which are relative to C<< /authors/id/ >>

In CPAN::InGit, C<< /modules/02packages.details.txt >> is stored uncompressed, and
gzipped as it is served.  Each author dist is stored as a .tar.gz file and a metadata file with
extension .meta and may also optionally be unpacked at a directory of the same name minus the
.tar.gz extension.  A special author "LOCAL" is used for custom overrides of upstream packages.

Summary:

  /                                                 # browsable tree index
  /modules/?filter=TEXT&after=MODULE                # filtered module list
  /modules/02packages.details.txt                   # index of the mirror
  /authors/id/D/DP/DPARIS/Crypt-DES-2.07.tar.gz     # copy of upstream
  /authors/id/D/DP/DPARIS/Crypt-DES-2.07.meta       # extracted metadata
  /authors/id/L/LO/LOCAL/Crypt-DES-2.07_01/...      # untarred customized dist
  /authors/id/L/LO/LOCAL/Crypt-DES-2.07_01.meta     # untarred customized dist's metadata

=head2 Distribution Contents

These routes exist only when the C<browse_dists> option of L</mount> is enabled.
A path that continues beyond the file name of a distribution archive refers to the contents
of that distribution.  The files of the distribution are found directly beneath the archive
name (the customary wrapper directory of the archive is not part of the path) and names
beginning with C<~> are special views of the distribution:

  /authors/id/D/DP/DPARIS/Crypt-DES-2.07.tar.gz/            # directory listing
  /authors/id/D/DP/DPARIS/Crypt-DES-2.07.tar.gz/lib/        # directory listing
  /authors/id/D/DP/DPARIS/Crypt-DES-2.07.tar.gz/DES.pm      # one file
  /authors/id/D/DP/DPARIS/Crypt-DES-2.07.tar.gz/~changes    # the change log, whatever its name
  /authors/id/D/DP/DPARIS/Crypt-DES-2.07.tar.gz/~meta       # CPAN Meta (version 2) as JSON
  /authors/id/D/DP/DPARIS/Crypt-DES-2.07.tar.gz/~diff?to=D/DP/DPARIS/Crypt-DES-2.08.tar.gz

All of these accept a query parameter C<source> naming one of the tree's
C<default_import_sources>, to look for the distribution in that tree instead.  See
L</serve_dist_diff> for the parameters of C<~diff>.

=head2 mount

  my $route= app->routes->any('/pan');
  my $repo= CPAN::InGit->new(git_repo => '/path/to/.git');
  CPAN::InGit::Server->mount($route, $repo, app => app, %options);
  # %options:
  #   archive_tree => $ArchiveTree_obj,
  #   tree_cache => $branch_cache,
  #   tree_cache_limit => 20, # maximum number of trees to cache (default depends on serve_*)
  #   index_branches => 1, # optionally list local CPAN archive branches
  #   serve_tags => 1,       # also serve the trees of tags
  #   serve_commits => 1,    # also serve the tree of any commit
  #   browse_dists => 1,     # browse and compare the contents of distributions

This class method sets up the routes for serving the mirror under a provided route.
C<$route> is the route under which you want to serve the 'PAN.
The C<app> option supplies the owning Mojolicious application and is required for
multi-tree mounts, to install the C<before_routes> path-rewriting hook.

If you specify 'archive_tree', that `PAN will be directly mounted at the route.
Otherwise, the current head of every branch (and the trees of tags and commits, if you enable
L</serve_tags> or L</serve_commits>) will be mounted as:

  /                                                 # repository index
  /~static/...                                      # static files served publicly
  /~branch/:branch_name/*tree                       # branch, with '/' replaced by '~'
  /~tag/:tag_name/*tree                             # tag, with '/' replaced by '~' (serve_tags)
  /~commit/:sha1/*tree                              # SHA-1 Hex commit ID (serve_commits)
  /*name/*tree                                      # branch, else tag, else commit
  /HEAD/*tree                                       # the branch checked out, if any

The route's root serves a repository index; C<index_branches> enables
branch links on that page and defaults to false.

A mirror whose C<upstream_url> is not allowed by L<CPAN::InGit/allowed_upstreams> is served
without fetching anything from upstream.

C<browse_dists> enables the L</Distribution Contents> routes, and defaults to false.
Without it, a path beyond the file name of a distribution archive is not found, and the
index links each distribution to its archive file.  Browsing and comparing the contents of
distributions unpacks each archive once into L<CPAN::InGit/dist_cache_repo>, which uses disk
space and CPU time at the request of any client (within the limits of
L<CPAN::InGit::MutableTree/import_from_archive>).

Files in C<share/public> are served verbatim under C<~static/> within the mount,
using Mojo's static file handler.

Responses have an C<ETag> derived from the Git objects they are built from (the blob of a
file, or the trees and package indexes behind a generated page), and C<Cache-Control: no-cache>,
so a client or proxy that has a response can revalidate it, and the server answers C<304 Not
Modified> without generating anything.  Files of a specific commit (C</~commit/SHA1/authors/...>)
are marked C<immutable>.  Generated output is reproducible, so the same ETag always means the
same bytes.  CPAN clients generally don't revalidate, so a busy server benefits from a caching
reverse proxy in front of it.  The gzipped C<02packages.details.txt.gz> of each cached tree is
kept in memory, because every client downloads it.

The C<~branch>, C<~tag>, and C<~commit> prefixes are followed by a single path component that
unambiguously represents a tree; branch and tag names containing '/' have that character
replaced by '~'.  In the last form, path components are consumed from the URL in sequence until
it matches a branch or tag or SHA1 (trying at most 16 components), which is convenient but can
be ambiguous.  For example,
if a tag named C<issue> exists and a branch named C<issue/123> exists, a url for
C<< issue/123/modules >> resolves to the path C<< 123/modules >> within tag "issue", and does
not find the branch.  Most users won't have overlapping branches and tags, though, so these
URLs are more convenient.

=head1 VERSION

version 0.012

=head1 AUTHOR

Michael Conrad <mike@nrdvana.net>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Michael Conrad, and IntelliTree Solutions.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
