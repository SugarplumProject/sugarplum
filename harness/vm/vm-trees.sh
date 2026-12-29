#!/usr/bin/env bash
# Sourced by vm-current.sh: ssh and scp wrappers, and what vm-bootstrap.sh puts a Big Sur media tree on the Debian VM with:
# prepare_opencl, which changes the OpenCL tree for the system image, and stage_tree, which copies a tree under a content signature
# (harness/tools/tree-sig.py). Needs $here (harness/vm), $root (the repository), log and die, and vm-env.sh sourced with the VM
# selected. Sets no shell options.
# stage_tree compares the VM's signature with the source's and copies only when they differ. It writes the signature to
# DEST.sig, which runtime/image.py takes for what is in the tree.
# shellcheck disable=SC2154

# vmx never reads the caller's stdin (inside `while read` loops ssh would eat it); vmx_in forwards stdin.
vmx() { "$here/vm-ssh.sh" "$@" 2>/dev/null </dev/null; }
vmx_in() { "$here/vm-ssh.sh" "$@" 2>/dev/null; }
vmx_loud() { "$here/vm-ssh.sh" "$@"; }
vmcp() { "$here/vm-scp.sh" "$@"; }
clone() { cp -cR "$@" 2>/dev/null || cp -R "$@"; }
tree_sig() { python3 -I "$root/harness/tools/tree-sig.py" "$1"; }
# Remote signature of a directory under the VM home, computed by the same script (sent over stdin).
vm_tree_sig() { vmx_in "python3 -I - $(printf %q "$1")" < "$root/harness/tools/tree-sig.py" || true; }

# prepare_opencl MEDIA TREE: the extracted OpenCL files as the system image needs them. OpenGL's client opens its variant without a
# daemon as Libraries/libCoreVMClient.mono.dylib, which Big Sur does not ship: this puts the one for LLVM 3.2 there. (The one in
# 3600 needs a newer LLVM than OpenCL's Vectorizer.dylib, and crashes in it.) That one links an LLVM of its own in 3425AMD. It
# gets the LLVM that the rest of OpenCL uses, which has the same version and all it needs, so that the app loads only one.
prepare_opencl() {
    local clt=/Library/Developer/CommandLineTools/usr/bin libraries=System/Library/Frameworks/OpenGL.framework/Versions/A/Libraries
    local client=$2/$libraries/libCoreVMClient.mono.dylib links
    mkdir -p "$2" || die "cannot create $2"
    clone "$1/." "$2/" || die "cannot copy $1"
    mv "$2/$libraries/3425AMD/libCoreVMClient.mono.dylib" "$client" || die "$1 has no OpenGL client without a daemon"
    rmdir "$2/$libraries/3425AMD" || die "$1 has more files in 3425AMD than the client"
    links=$("$clt/otool" -L "$client") || die "otool cannot read $client"
    [[ $links == *"/$libraries/3425AMD/libLLVMContainer.dylib "* ]] || die "$client does not link the LLVM in 3425AMD"
    # It warns that the signature is no longer valid. Darling does not check it.
    "$clt/install_name_tool" -change "/$libraries/3425AMD/libLLVMContainer.dylib" "/$libraries/libLLVMContainer.dylib" "$client" 2>/dev/null ||
        die "cannot change the LLVM that $client links"
}

stage_tree() { # name tree dest
    local name=$1 tree=$2 dest=$3 want have
    want=$(tree_sig "$tree")
    have=$(vm_tree_sig "$dest")
    if [[ $have != "$want" ]]; then
        log "staging tree $name to ~/$dest"
        vmx "rm -rf ~/$dest.new && mkdir -p ~/$dest.new"
        COPYFILE_DISABLE=1 tar -C "$tree" -cf - . | vmx_loud "tar -xpf - -C ~/$dest.new"
        have=$(vm_tree_sig "$dest.new")
        [[ $have == "$want" ]] || die "tree $name arrived with signature ${have:0:12}, expected ${want:0:12}"
        vmx "rm -rf ~/$dest.old; if [ -e ~/$dest ]; then mv ~/$dest ~/$dest.old; fi; mv ~/$dest.new ~/$dest; rm -rf ~/$dest.old"
    fi
    printf '%s\n' "$want" | vmx_in "cat > ~/$dest.sig.new && mv -f ~/$dest.sig.new ~/$dest.sig"
}
