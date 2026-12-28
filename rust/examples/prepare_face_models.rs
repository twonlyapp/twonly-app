//! Convert the face filter models from ONNX to the NNEF artifacts shipped in
//! the app. See `rust/models/README.md`.

use sha2::{Digest, Sha256};
use std::path::Path;
use tract_onnx::prelude::*;

fn main() -> anyhow::Result<()> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));

    for name in ["face_detector", "face_mesh"] {
        let source = std::fs::read(root.join(format!("target/face_models/{name}.onnx")))?;
        let model = tract_onnx::onnx()
            .model_for_read(&mut &source[..])?
            .into_typed()?
            .into_decluttered()?;
        let mut bytes = Vec::new();
        tract_nnef::nnef().write_to_tar_with_config(&model, &mut bytes, false, true)?;
        std::fs::write(root.join(format!("models/{name}.nnef.tar")), &bytes)?;

        println!("{name}: {}", hex::encode(Sha256::digest(&bytes)));
    }

    Ok(())
}
