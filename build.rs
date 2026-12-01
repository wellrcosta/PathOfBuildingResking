//! Embeds each app's icon in its Windows executable (a no-op on other platforms).

fn main() {
    for (resource, bin) in [("assets/icon/poe1.rc", "PathOfBuildingResking"), ("assets/icon/poe2.rc", "PathOfBuildingResking2")] {
        embed_resource::compile_for(resource, [bin], embed_resource::NONE)
            .manifest_required()
            .unwrap_or_else(|err| panic!("cannot embed {resource}: {err}"));
    }
    println!("cargo:rerun-if-changed=assets/icon");
}
