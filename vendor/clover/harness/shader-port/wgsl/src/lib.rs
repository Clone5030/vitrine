use naga::back::msl;
use std::ffi::{c_char, CStr, CString};
use std::ptr;

fn translate(source: &str) -> Result<String, String> {
    let module = naga::front::wgsl::parse_str(source).map_err(|e| e.emit_to_string(source))?;
    let info = naga::valid::Validator::new(
        naga::valid::ValidationFlags::all(),
        naga::valid::Capabilities::default(),
    )
    .validate(&module)
    .map_err(|e| e.emit_to_string(source))?;

    // Reject resources outside the host contract, including unused declarations:
    // never silently assign dummy Metal slots.
    for (_, global) in module.global_variables.iter() {
        let Some(binding) = global.binding else {
            continue;
        };
        let compatible = binding.group == 0
            && match binding.binding {
                0 => global.space == naga::AddressSpace::Uniform,
                1 => matches!(
                    module.types[global.ty].inner,
                    naga::TypeInner::Sampler { comparison: false }
                ),
                2..=7 => matches!(
                    module.types[global.ty].inner,
                    naga::TypeInner::Image {
                        dim: naga::ImageDimension::D2,
                        arrayed: false,
                        class: naga::ImageClass::Sampled {
                            kind: naga::ScalarKind::Float,
                            multi: false,
                        },
                    }
                ),
                _ => false,
            };
        if !compatible {
            return Err(format!(
                "unsupported resource @group({}) @binding({}); expected uniform 0, sampler 1, float texture_2d 2..7 in group 0",
                binding.group, binding.binding
            ));
        }
    }

    let mut resources = msl::EntryPointResources::default();
    resources.resources.insert(
        naga::ResourceBinding {
            group: 0,
            binding: 0,
        },
        msl::BindTarget {
            buffer: Some(0),
            ..Default::default()
        },
    );
    resources.resources.insert(
        naga::ResourceBinding {
            group: 0,
            binding: 1,
        },
        msl::BindTarget {
            sampler: Some(msl::BindSamplerTarget::Resource(0)),
            ..Default::default()
        },
    );
    for binding in 2..=7 {
        resources.resources.insert(
            naga::ResourceBinding { group: 0, binding },
            msl::BindTarget {
                texture: Some((binding - 2) as u8),
                ..Default::default()
            },
        );
    }
    let mut options = msl::Options {
        lang_version: (2, 4),
        fake_missing_bindings: false,
        ..Default::default()
    };
    for entry in &module.entry_points {
        options
            .per_entry_point_map
            .insert(entry.name.clone(), resources.clone());
    }
    let (source, translation) =
        msl::write_string(&module, &info, &options, &msl::PipelineOptions::default())
            .map_err(|e| format!("MSL translation: {e}"))?;
    for (entry, name) in module
        .entry_points
        .iter()
        .zip(translation.entry_point_names)
    {
        let name = name.map_err(|e| format!("MSL entry {}: {e}", entry.name))?;
        if matches!(
            entry.name.as_str(),
            "chromaVertex" | "chromaFragment" | "chromaStateFragment"
        ) && name != entry.name
        {
            return Err(format!("MSL entry name changed: {} -> {name}", entry.name));
        }
    }
    Ok(source)
}

fn owned(text: String) -> *mut c_char {
    // Diagnostics can include user input; keep embedded NULs from truncating C strings.
    CString::new(text.replace('\0', "\\0")).unwrap().into_raw()
}

/// Translate fully assembled WGSL to Metal 2.4 source.
///
/// # Safety
/// `wgsl` must be NULL or a readable NUL-terminated string. `error`, if non-NULL,
/// must point to writable pointer storage, disjoint from the input.
#[no_mangle]
pub unsafe extern "C" fn clover_msl(wgsl: *const c_char, error: *mut *mut c_char) -> *mut c_char {
    if !error.is_null() {
        *error = ptr::null_mut();
    }
    let result = std::panic::catch_unwind(|| {
        if wgsl.is_null() {
            return Err("WGSL input is NULL".to_owned());
        }
        let source = CStr::from_ptr(wgsl)
            .to_str()
            .map_err(|e| format!("WGSL must be UTF-8: {e}"))?;
        translate(source)
    })
    .unwrap_or_else(|_| Err("internal WGSL compiler panic".to_owned()));
    match result {
        Ok(source) => owned(source),
        Err(message) => {
            if !error.is_null() {
                *error = owned(message);
            }
            ptr::null_mut()
        }
    }
}

/// # Safety
/// `p` must be NULL or an unfreed pointer returned by this library.
#[no_mangle]
pub unsafe extern "C" fn clover_free(p: *mut c_char) {
    if !p.is_null() {
        drop(CString::from_raw(p));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resource_contract_and_reflection_names() {
        let msl = translate(include_str!("../tests/smoke.wgsl")).unwrap();
        for token in [
            "chromaVertex(",
            "chromaFragment(",
            "chromaStateFragment(",
            "[[buffer(0)]]",
            "[[sampler(0)]]",
            "paramSlots;",
            "paramSlotsMore;",
            "time;",
            "resolution;",
            "inner[4]",
            "chromaArtworkTexture",
            "chromaPreviousTexture",
        ] {
            assert!(msl.contains(token), "missing {token}:\n{msl}");
        }
        for slot in 0..6 {
            assert!(msl.contains(&format!("[[texture({slot})]]")));
        }
    }

    #[test]
    fn invalid_inputs_and_ownership() {
        unsafe {
            let mut error = ptr::null_mut();
            assert!(clover_msl(ptr::null(), &mut error).is_null());
            assert!(!error.is_null());
            clover_free(error);
            let invalid = CString::new("not wgsl").unwrap();
            assert!(clover_msl(invalid.as_ptr(), &mut error).is_null());
            assert!(!error.is_null());
            clover_free(error);
            let invalid_utf8 = [0xffu8, 0];
            assert!(clover_msl(invalid_utf8.as_ptr().cast(), &mut error).is_null());
            clover_free(error);
            assert!(clover_msl(invalid.as_ptr(), ptr::null_mut()).is_null());
            let good = CString::new(include_str!("../tests/smoke.wgsl")).unwrap();
            let output = clover_msl(good.as_ptr(), &mut error);
            assert!(!output.is_null());
            assert!(error.is_null());
            assert!(CStr::from_ptr(output)
                .to_str()
                .unwrap()
                .contains("chromaFragment("));
            clover_free(output);
            clover_free(ptr::null_mut());
        }
    }

    #[test]
    fn rejects_unknown_resource_slots() {
        let source = include_str!("../tests/smoke.wgsl").replace("@binding(7)", "@binding(8)");
        assert!(translate(&source)
            .unwrap_err()
            .contains("unsupported resource"));
    }

    #[test]
    fn naga_suffixes_trailing_digit_names() {
        let source = include_str!("../tests/smoke.wgsl").replace("paramSlotsMore", "paramSlots2");
        let msl = translate(&source).unwrap();
        assert!(msl.contains("paramSlots2_;"));
    }
}
