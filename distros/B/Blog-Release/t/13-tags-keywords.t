#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Config;
use Blog::Release::Post;
use Blog::Release::Post::Lingua;

my $tmpdir = create_test_repo();

create_config();

my $config = new_config(config_file => 'release.yml');

write_file('content/article/post1.md', <<'EOF');
---
title: Git Basics
description: Introduction to git version control
tags: ["git"]
slug: git-basics
draft: true
---
Git is a version control system. Use git commit to save changes.
Git branches help manage features.
EOF

  write_file('content/article/post2.md', <<'EOF');
---
title: Docker Guide
description: Container deployment with Docker
tags: ["docker"]
slug: docker-guide
draft: true
---
Docker containers package applications. Use docker run to start containers.
Docker images are the blueprint.
EOF

  write_file('content/article/post3.md', <<'EOF');
---
title: Advanced Git
description: Deep dive into git internals
tags: ["git"]
slug: advanced-git
draft: true
---
Git rebase rewrites history. Git merge combines branches.
Understanding git internals helps troubleshooting.
EOF


# Test: Basic clean_content - strips code blocks
{
  write_file('content/article/test-clean.md', <<'EOF');
---
title: Test Post
description: Test description for clean content functionality
tags: ["test"]
slug: test-clean-slug
draft: true
---
This is regular text.
```bash
echo "this is code"
ls -la
```

More regular text here.
EOF

  my $post = Blog::Release::Post->new(
    file   => 'content/article/test-clean.md',
    config => $config
  );

  my $nlp = Blog::Release::Post::Lingua->new(
    content => $post->content(),
    config  => $config,
  );
  my $clean = $nlp->content;

  unlike($clean, qr/echo "this is code"/, 'code blocks removed');
  unlike($clean, qr/```/,                 'code fences removed');
  like($clean, qr/This is regular text/, 'regular text preserved');
  like($clean, qr/More regular text/,    'text after code preserved');
}

# Test: Strip inline code
{
  write_file('content/article/test-inline.md', <<'EOF');
---
title: Test Inline Code
description: Testing inline code removal
tags: ["test"]
slug: test-inline-slug
draft: true
---
Use the `git commit` command to save changes.

The `ls -la` shows all files.
EOF

  my $post = Blog::Release::Post->new(
    file   => 'content/article/test-inline.md',
    config => $config
  );

  my $nlp = Blog::Release::Post::Lingua->new(
    content => $post->content(),
    config  => $config,

  );
  my $clean = $nlp->content;

  unlike($clean, qr/`/, 'inline backticks removed');
  like($clean, qr/git commit/, 'code text preserved');
  like($clean, qr/ls -la/,     'command text preserved');
}

# Test: Strip HTML tags
{
  write_file('content/article/test-html.md', <<'EOF');
---
title: Test HTML
description: Testing HTML tag removal
tags: ["test"]
slug: test-html-slug
draft: true
---
This has <strong>bold text</strong> and <em>italic</em>.

<div class="note">
Important note here.
</div>
EOF

  my $post = Blog::Release::Post->new(
    file   => 'content/article/test-html.md',
    config => $config
  );

  my $nlp = Blog::Release::Post::Lingua->new(
    content => $post->content(),
    config  => $config,
  );
  my $clean = $nlp->content;

  unlike($clean, qr/<strong>/,   'HTML tags removed');
  unlike($clean, qr/<\/strong>/, 'closing tags removed');
  like($clean, qr/bold text/,      'text content preserved');
  like($clean, qr/Important note/, 'div content preserved');
}

# Test: Strip URLs
{
  write_file('content/article/test-urls.md', <<'EOF');
---
title: Test URLs
description: Testing URL removal
tags: ["test"]
slug: test-urls-slug
draft: true
---
Check out https://example.com for more info.

See http://docs.example.com/guide for details.
EOF

  my $post = Blog::Release::Post->new(
    file   => 'content/article/test-urls.md',
    config => $config
  );

  my $nlp = Blog::Release::Post::Lingua->new(
    content => $post->content(),
    config  => $config
  );
  my $clean = $nlp->content;

  unlike($clean, qr/https:\/\/example\.com/,      'HTTPS URLs removed');
  unlike($clean, qr/http:\/\/docs\.example\.com/, 'HTTP URLs removed');
  like($clean, qr/Check out/,     'text before URL preserved');
  like($clean, qr/for more info/, 'text after URL preserved');
}

# Test: Hugo shortcodes (if plugin installed)
SKIP: {
  skip "Shortcode plugins not yet implemented", 2;

  write_file('content/article/test-shortcode.md', <<'EOF');
---
title: Test Shortcodes
description: Testing shortcode removal
tags: ["test"]
slug: test-shortcode-slug
draft: true
---
{{< details summary="Click here" >}}
Hidden content inside details.
{{< /details >}}

Regular text after shortcode.
EOF

  my $post = Blog::Release::Post->new(
    file   => 'content/article/test-shortcode.md',
    config => $config
  );

  my $nlp = Blog::Release::Post::Lingua->new(
    content => $post->content(),
    config  => $config,
  );
  my $clean = $nlp->content;

  unlike($clean, qr/\{\{</, 'shortcode markup removed');
  like($clean, qr/Hidden content/, 'shortcode content preserved');
}

# Test: Complex mixed content
{
  write_file('content/article/test-complex.md', <<'EOF');
---
title: Complex Content
description: Testing all cleanup features together
tags: ["test"]
slug: test-complex-slug
draft: true
---
Regular paragraph with `inline code` here.
```python
def hello():
    print("world")
```

More text with https://example.com and <strong>HTML</strong>.

Final paragraph.
EOF

  my $post = Blog::Release::Post->new(
    file   => 'content/article/test-complex.md',
    config => $config
  );

  my $nlp = Blog::Release::Post::Lingua->new(
    content => $post->content(),
    config  => $config,
  );
  my $clean = $nlp->content;

  unlike($clean, qr/```/,       'no code fences');
  unlike($clean, qr/def hello/, 'code block content removed');
  unlike($clean, qr/`/,         'no backticks');
  unlike($clean, qr/https:/,    'URLs removed');
  unlike($clean, qr/<strong>/,  'HTML removed');

  like($clean, qr/Regular paragraph/, 'first paragraph preserved');
  like($clean, qr/inline code/,       'inline code text preserved');
  like($clean, qr/More text/,         'middle paragraph preserved');
  like($clean, qr/Final paragraph/,   'last paragraph preserved');
}

{

  write_file('content/article/post4.md', <<'EOF');
---
title: Kubernetes Deployment
description: Orchestrating containers with Kubernetes
tags: ["kubernetes"]
slug: kubernetes-deployment
draft: true
---
Kubernetes orchestrates containerized applications across clusters.
Use kubectl to manage Kubernetes resources like pods and deployments.
Kubernetes namespaces provide isolation between environments.
EOF

  my @corpus_posts = (
    Blog::Release::Post->new(file => 'content/article/post1.md', config => $config),
    Blog::Release::Post->new(file => 'content/article/post2.md', config => $config),
    Blog::Release::Post->new(file => 'content/article/post3.md', config => $config),
  );

  my $current_post = Blog::Release::Post->new(
    file => 'content/article/post4.md',
    config => $config
  );

  my $lingua = Blog::Release::Post::Lingua->new(
    content => $current_post->content,
    corpus  => \@corpus_posts,
    plugins => [],
    config  => $config,
  );

  my $tags = $lingua->tags;
  my $keywords = $lingua->keywords;

  ok(scalar(@$tags) > 0, 'extracted tags');
  ok(scalar(@$keywords) > 0, 'extracted keywords');
}

done_testing();
