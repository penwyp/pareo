// macOS SDK 提供 libcmark-gfm，Swift 只引入读取语法树所需的 C 接口。
#include <stddef.h>
typedef struct cmark_node cmark_node;
typedef struct cmark_parser cmark_parser;
typedef struct cmark_syntax_extension cmark_syntax_extension;
void cmark_gfm_core_extensions_ensure_registered(void);
cmark_syntax_extension *cmark_find_syntax_extension(const char *);
cmark_parser *cmark_parser_new(int);
int cmark_parser_attach_syntax_extension(cmark_parser *, cmark_syntax_extension *);
void cmark_parser_feed(cmark_parser *, const char *, size_t);
cmark_node *cmark_parser_finish(cmark_parser *);
void cmark_parser_free(cmark_parser *);
void cmark_node_free(cmark_node *);
cmark_node *cmark_node_first_child(cmark_node *);
cmark_node *cmark_node_next(cmark_node *);
const char *cmark_node_get_type_string(cmark_node *);
const char *cmark_node_get_literal(cmark_node *);
const char *cmark_node_get_fence_info(cmark_node *);
const char *cmark_node_get_url(cmark_node *);
int cmark_node_get_heading_level(cmark_node *);
int cmark_node_get_list_start(cmark_node *);
int cmark_node_get_list_type(cmark_node *);
int cmark_node_get_start_line(cmark_node *);
int cmark_node_get_end_line(cmark_node *);
