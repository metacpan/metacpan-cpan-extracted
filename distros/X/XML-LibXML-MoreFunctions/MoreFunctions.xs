#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"


#include <math.h>
#include <stdlib.h>
#include <string.h>

#include <libxml/xmlmemory.h>
#include <libxml/tree.h>
#include <libxml/parser.h>
#include <libxml/xpath.h>
#include <libxml/xpathInternals.h>
#include <libxml/hash.h>
#include <libxml/xmlerror.h>


static void
xmlXPathEndsWithFunction (xmlXPathParserContextPtr ctxt, int nargs) 
{
  xmlXPathObjectPtr hay, needle;
  int m, n; 
  int v = 0;

  CHECK_ARITY (2);

  CAST_TO_STRING;
  CHECK_TYPE (XPATH_STRING);
  needle = valuePop (ctxt);

  CAST_TO_STRING;
  hay = valuePop (ctxt);

  if ((hay == NULL) || (hay->type != XPATH_STRING)) 
    {
      xmlXPathFreeObject (hay); 
      xmlXPathFreeObject (needle);
      XP_ERROR (XPATH_INVALID_TYPE);
    }

  m = xmlStrlen (hay->stringval);
  n = xmlStrlen (needle->stringval);

  if (m >= n) 
    if (! xmlStrncmp (hay->stringval + (m - n), needle->stringval, n)) 
      v = 1;

  valuePush (ctxt, xmlXPathNewBoolean (v));

  xmlXPathFreeObject (hay); 
  xmlXPathFreeObject (needle);
}


static void
xmlXPathStringJoinFunction (xmlXPathParserContextPtr ctxt, int nargs) 
{
  xmlXPathObjectPtr nodeset = NULL, separator = NULL;
  xmlBufferPtr buf = NULL;
  xmlChar * res = NULL; 
  int i;

  if ((nargs != 1) && (nargs != 2))
    XP_ERROR (XPATH_INVALID_ARITY);

  CHECK_ARITY (nargs);

  if (nargs == 2)
    {
      CAST_TO_STRING;
      CHECK_TYPE (XPATH_STRING);
      separator = valuePop (ctxt);
    }

  nodeset = valuePop (ctxt);

  if ((nodeset == NULL) ||
      ((nodeset->type != XPATH_NODESET) &&
       (nodeset->type != XPATH_XSLT_TREE)))
    {
      xmlXPathFreeObject (nodeset); 
      xmlXPathFreeObject (separator); 
      XP_ERROR (XPATH_INVALID_TYPE);
    }

  buf = xmlBufferCreate ();

  if (buf == NULL)
    goto memory_error;

  /* Avoid a reallocation for each item */
  xmlBufferSetAllocationScheme (buf, XML_BUFFER_ALLOC_DOUBLEIT);

  if (nodeset->nodesetval != NULL)
    {
      xmlXPathNodeSetSort (nodeset->nodesetval);

      for (i = 0; i < nodeset->nodesetval->nodeNr; i++)
        {
          /* Get the string value whatever the kind of node (attributes and 
             namespaces are not xmlNode structures) */
          xmlChar * str = xmlXPathCastNodeToString (nodeset->nodesetval->nodeTab[i]);
          int err = str == NULL;

          if ((! err) && (i > 0) && (separator != NULL) && (separator->stringval[0] != 0))
            err = xmlBufferCat (buf, separator->stringval) != 0;

          if ((! err) && (str[0] != 0))
            err = xmlBufferCat (buf, str) != 0;

          xmlFree (str);

          if (err)
            goto memory_error;
        }
    }

  if (xmlBufferLength (buf) > 0)
    res = xmlBufferDetach (buf);
  else
    res = xmlStrdup ((const xmlChar *)"");

  if (res == NULL)
    goto memory_error;

  /* The new object owns res */
  valuePush (ctxt, xmlXPathWrapString (res));

  xmlBufferFree (buf);
  xmlXPathFreeObject (nodeset); 
  xmlXPathFreeObject (separator); 

  return;

memory_error:

  if (buf != NULL)
    xmlBufferFree (buf);

  xmlXPathFreeObject (nodeset); 
  xmlXPathFreeObject (separator); 

  XP_ERROR (XPATH_MEMORY_ERROR);
}


/* Report an error with our own message, and stop the evaluation */

static void
raiseError (xmlXPathParserContextPtr ctxt, const char * msg)
{
  xmlError err;

  memset (&err, 0, sizeof (err));
  err.domain  = XML_FROM_XPATH;
  err.code    = XML_XPATH_EXPR_ERROR;
  err.level   = XML_ERR_ERROR;
  err.message = (char *)msg;

  ctxt->error = XPATH_EXPR_ERROR;

  if (ctxt->context->error != NULL)
    ctxt->context->error (ctxt->context->userData, &err);
  else if (xmlStructuredError != NULL)
    xmlStructuredError (xmlStructuredErrorContext, &err);
  else
    xmlGenericError (xmlGenericErrorContext, "%s", msg);
}

static int
isNodeSet (xmlXPathObjectPtr obj)
{
  return (obj != NULL) && ((obj->type == XPATH_NODESET) || (obj->type == XPATH_XSLT_TREE));
}

static int
nodeCount (xmlXPathObjectPtr obj)
{
  return obj->nodesetval != NULL ? obj->nodesetval->nodeNr : 0;
}

/* Functions implemented in Perl (_dispatch in MoreFunctions.pm); arguments are strings */

#define MAXARGS 4

static void
callPerl (xmlXPathParserContextPtr ctxt, int nargs, const char * name, 
          int minargs, int maxargs, xmlXPathObjectType type)
{
  dTHX;
  xmlChar * args[MAXARGS] = { NULL, NULL, NULL, NULL };
  xmlChar * res = NULL;
  int i, n, ok = 0, err = 0;

  if ((nargs < minargs) || (nargs > maxargs))
    XP_ERROR (XPATH_INVALID_ARITY);

  CHECK_ARITY (nargs);

  for (i = nargs - 1; (i >= 0) && (! err); i--)
    {
      args[i] = xmlXPathPopString (ctxt);
      err = (args[i] == NULL) || xmlXPathCheckError (ctxt);
    }

  if (! err)
    {
      dSP;

      ENTER;
      SAVETMPS;
      PUSHMARK (SP);
      EXTEND (SP, nargs + 1);
      PUSHs (sv_2mortal (newSVpv (name, 0)));

      for (i = 0; i < nargs; i++)
        {
          SV * sv = sv_2mortal (newSVpv ((const char *)args[i], 0));
          SvUTF8_on (sv);
          PUSHs (sv);
        }

      PUTBACK;

      /* Catches exceptions, and returns (status, result or error message) */
      n = call_pv ("XML::LibXML::MoreFunctions::_dispatch", G_ARRAY);

      SPAGAIN;

      if (n == 2)
        {
          SV * sv = POPs;
          SV * st = POPs;
          ok  = SvTRUE (st);
          res = xmlStrdup ((const xmlChar *)SvPVutf8_nolen (sv));
        }
      else
        SP -= n;

      PUTBACK;
      FREETMPS;
      LEAVE;
    }

  for (i = 0; i < nargs; i++)
    xmlFree (args[i]);

  if (res == NULL)
    {
      if (! xmlXPathCheckError (ctxt))
        XP_ERROR (XPATH_MEMORY_ERROR);
    }
  else if (! ok)
    {
      raiseError (ctxt, (const char *)res);
      xmlFree (res);
    }
  else if (type == XPATH_BOOLEAN)
    {
      valuePush (ctxt, xmlXPathNewBoolean (res[0] == '1'));
      xmlFree (res);
    }
  else
    valuePush (ctxt, xmlXPathWrapString (res));
}

static void
xmlXPathMatchesFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  callPerl (ctxt, nargs, "matches", 2, 3, XPATH_BOOLEAN);
}

static void
xmlXPathReplaceFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  callPerl (ctxt, nargs, "replace", 3, 4, XPATH_STRING);
}

static void
xmlXPathLowerCaseFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  callPerl (ctxt, nargs, "lower-case", 1, 1, XPATH_STRING);
}

static void
xmlXPathUpperCaseFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  callPerl (ctxt, nargs, "upper-case", 1, 1, XPATH_STRING);
}

/* The order of UTF-8 bytes is the order of code points */

static void
xmlXPathCompareFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  xmlChar * a = NULL, * b = NULL;
  int c = 0;

  CHECK_ARITY (2);

  b = xmlXPathPopString (ctxt);
  a = xmlXPathPopString (ctxt);

  if ((a != NULL) && (b != NULL))
    c = strcmp ((const char *)a, (const char *)b);
  else if (! xmlXPathCheckError (ctxt))
    xmlXPathErr (ctxt, XPATH_MEMORY_ERROR);

  xmlFree (a);
  xmlFree (b);

  if (! xmlXPathCheckError (ctxt))
    valuePush (ctxt, xmlXPathNewFloat ((double)((c > 0) - (c < 0))));
}

#define SPACES " \t\r\n"

static int
hasToken (const char * str, const char * token, size_t len)
{
  while (*(str += strspn (str, SPACES)))
    {
      size_t n = strcspn (str, SPACES);
      if ((n == len) && (! strncmp (str, token, n)))
        return 1;
      str += n;
    }
  return 0;
}

static void
xmlXPathContainsTokenFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  xmlXPathObjectPtr obj = NULL;
  xmlChar * token = NULL;
  const char * t;
  size_t len;
  int i, v = 0, err = 0;

  CHECK_ARITY (2);

  token = xmlXPathPopString (ctxt);

  if (token == NULL)
    {
      if (! xmlXPathCheckError (ctxt))
        xmlXPathErr (ctxt, XPATH_MEMORY_ERROR);
      return;
    }

  /* Spaces around the token are ignored; a token with spaces inside never matches */
  t = (const char *)token;
  t += strspn (t, SPACES);
  for (len = strlen (t); (len > 0) && strchr (SPACES, t[len-1]); len--);

  if (! isNodeSet (ctxt->value))
    xmlXPathStringFunction (ctxt, 1);

  obj = valuePop (ctxt);

  if (obj == NULL)
    err = 1;
  else if (isNodeSet (obj))
    for (i = 0; (i < nodeCount (obj)) && (! v) && (! err) && (len > 0); i++)
      {
        xmlChar * str = xmlXPathCastNodeToString (obj->nodesetval->nodeTab[i]);
        err = str == NULL;
        v = (! err) && hasToken ((const char *)str, t, len);
        xmlFree (str);
      }
  else if ((obj->stringval != NULL) && (len > 0))
    v = hasToken ((const char *)obj->stringval, t, len);

  xmlXPathFreeObject (obj);
  xmlFree (token);

  if (err)
    XP_ERROR (XPATH_MEMORY_ERROR);

  valuePush (ctxt, xmlXPathNewBoolean (v));
}

/* XPath 1.0 has no sequences of strings: return the first node for each value */

static void
xmlXPathDistinctValuesFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  xmlXPathObjectPtr obj = NULL;
  xmlNodeSetPtr set = NULL;
  xmlHashTablePtr hash = NULL;
  int i, err = 0;

  CHECK_ARITY (1);

  obj = valuePop (ctxt);

  if (! isNodeSet (obj))
    {
      xmlXPathFreeObject (obj);
      XP_ERROR (XPATH_INVALID_TYPE);
    }

  set  = xmlXPathNodeSetCreate (NULL);
  hash = xmlHashCreate (nodeCount (obj));
  err  = (set == NULL) || (hash == NULL);

  if (obj->nodesetval != NULL)
    xmlXPathNodeSetSort (obj->nodesetval);

  for (i = 0; (i < nodeCount (obj)) && (! err); i++)
    {
      xmlNodePtr node = obj->nodesetval->nodeTab[i];
      xmlChar * str = xmlXPathCastNodeToString (node);

      if (str == NULL)
        err = 1;
      else if (xmlHashLookup (hash, str) == NULL)
        err = (xmlHashAddEntry (hash, str, (void *)hash) != 0)
           || (xmlXPathNodeSetAddUnique (set, node) != 0);

      xmlFree (str);
    }

  if (hash != NULL)
    xmlHashFree (hash, NULL);

  xmlXPathFreeObject (obj);

  if (err)
    {
      xmlXPathFreeNodeSet (set);
      XP_ERROR (XPATH_MEMORY_ERROR);
    }

  valuePush (ctxt, xmlXPathWrapNodeSet (set));
}

/* min, max, avg: NaN if there is no value, or if a value is not a number */

static void
aggregate (xmlXPathParserContextPtr ctxt, int nargs, char op)
{
  xmlXPathObjectPtr obj = NULL;
  double r = xmlXPathNAN;
  int i, n;

  CHECK_ARITY (1);

  if (! isNodeSet (ctxt->value))
    {
      /* A single value */
      xmlXPathNumberFunction (ctxt, 1);
      return;
    }

  obj = valuePop (ctxt);
  n = nodeCount (obj);

  for (i = 0; i < n; i++)
    {
      double x = xmlXPathCastNodeToNumber (obj->nodesetval->nodeTab[i]);
      if (i == 0)
        r = x;
      else if (op == 'a')
        r += x;
      else if (xmlXPathIsNaN (x) || ((op == '<') && (x < r)) || ((op == '>') && (x > r)))
        r = x;
      if (xmlXPathIsNaN (r))
        break;
    }

  if ((op == 'a') && (n > 0))
    r /= n;

  xmlXPathFreeObject (obj);

  valuePush (ctxt, xmlXPathNewFloat (r));
}

static void
xmlXPathMinFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  aggregate (ctxt, nargs, '<');
}

static void
xmlXPathMaxFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  aggregate (ctxt, nargs, '>');
}

static void
xmlXPathAvgFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  aggregate (ctxt, nargs, 'a');
}

static void
xmlXPathAbsFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  double x;

  CHECK_ARITY (1);

  x = xmlXPathPopNumber (ctxt);

  if (! xmlXPathCheckError (ctxt))
    valuePush (ctxt, xmlXPathNewFloat (fabs (x)));
}

/* Round the exact decimal value of x, as required by the standard */

static double
roundHalfToEven (double x, double precision)
{
  if (xmlXPathIsNaN (precision))
    return xmlXPathNAN;

  /* No double has more than 1074 decimals */
  if (xmlXPathIsNaN (x) || xmlXPathIsInf (x) || (x == 0.) || (precision >= 1074.))
    return x;

  if (precision <= -310.)
    return 0.;

  if (precision > -1.)
    {
      /* printf is exact, and rounds ties to even */
      char buf[1500];
      snprintf (buf, sizeof (buf), "%.*f", (int)precision, x);
      return strtod (buf, NULL);
    }
  else
    {
      double m = pow (10., (double)(int)(-precision));
      double a = fabs (x), r, b;

      if (xmlXPathIsInf (m))
        return 0.;

      r = fmod (a, m);
      b = a - r;

      if ((r > m / 2.) || ((r == m / 2.) && (fmod (b, 2. * m) != 0.)))
        b += m;

      return x < 0. ? -b : b;
    }
}

static void
xmlXPathRoundHalfToEvenFunction (xmlXPathParserContextPtr ctxt, int nargs)
{
  double x, precision = 0.;

  if ((nargs != 1) && (nargs != 2))
    XP_ERROR (XPATH_INVALID_ARITY);

  CHECK_ARITY (nargs);

  if (nargs == 2)
    precision = xmlXPathPopNumber (ctxt);

  x = xmlXPathPopNumber (ctxt);

  if (! xmlXPathCheckError (ctxt))
    valuePush (ctxt, xmlXPathNewFloat (roundHalfToEven (x, precision)));
}

static const struct 
{ 
  const char * name; 
  xmlXPathFunction func; 
} functions[] = 
{
  { "abs",                 xmlXPathAbsFunction             },
  { "avg",                 xmlXPathAvgFunction             },
  { "compare",             xmlXPathCompareFunction         },
  { "contains-token",      xmlXPathContainsTokenFunction   },
  { "distinct-values",     xmlXPathDistinctValuesFunction  },
  { "ends-with",           xmlXPathEndsWithFunction        },
  { "lower-case",          xmlXPathLowerCaseFunction       },
  { "matches",             xmlXPathMatchesFunction         },
  { "max",                 xmlXPathMaxFunction             },
  { "min",                 xmlXPathMinFunction             },
  { "replace",             xmlXPathReplaceFunction         },
  { "round-half-to-even",  xmlXPathRoundHalfToEvenFunction },
  { "string-join",         xmlXPathStringJoinFunction      },
  { "upper-case",          xmlXPathUpperCaseFunction       },
  { NULL,                  NULL                            }
};


MODULE = XML::LibXML::MoreFunctions		PACKAGE = XML::LibXML::MoreFunctions		

PROTOTYPES: DISABLE

const char *
_libxml2Version ()
    CODE:
        RETVAL = xmlParserVersion;
    OUTPUT:
        RETVAL

void
registerFunctions (sv)
        SV * sv
    PREINIT:
        xmlXPathContextPtr ctxt = NULL;
        int i;
    CODE:
        if (! (sv_isobject (sv) && sv_derived_from (sv, "XML::LibXML::XPathContext")))
          croak ("registerFunctions: argument is not an XML::LibXML::XPathContext");
        ctxt = INT2PTR (xmlXPathContextPtr, SvIV (SvRV (sv)));
        if (ctxt == NULL) 
          croak ("registerFunctions: missing xpath context");
        for (i = 0; functions[i].name != NULL; i++)
          xmlXPathRegisterFunc (ctxt, (const xmlChar *)functions[i].name, functions[i].func);
