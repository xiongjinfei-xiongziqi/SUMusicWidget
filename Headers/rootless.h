#ifndef ROOTLESS_H
#define ROOTLESS_H

// Rootless (TrollStore / Dopamine) installs live under /var/jb.
#define ROOT_PATH_NS_VAR(path) ([NSString stringWithFormat:@"/var/jb%@", (path)])

#endif
