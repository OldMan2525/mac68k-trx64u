// The application's real core table under another name, for tests that need the compiled-in descriptors next to a table of their own (test_descgen: the record's core is
// compared with the compiled-in descriptor of the same core, while the start must not find that one).
// the Macintosh SE's app is its own build (run.sh macseapp): its table is its core only
#include "cores.h"
extern const CoreDesc macse_desc;              // cores.h lists the shared app's cores (cores/macse/app/lib holds this one)
extern const CoreDesc *const compiled_in_table[];
const CoreDesc *const compiled_in_table[] = { &macse_desc, 0 };
