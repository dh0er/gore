//! The "MARVIN" mark the game puts on a save once cheat mode was used in it.
//!
//! The game keeps ONE fact and derives the rest. `CheatMode_Enabled` in the game
//! state's generic data is what it asks before it unlocks an achievement or writes an
//! autosave. Whenever it saves, it copies that fact into `m_CheatMode`: into both
//! public blocks of the save, into the save's row in `PersistentDataList.sav` (the tag
//! in the load menu) and into the profile the save belongs to. Loading never turns a
//! copied flag back into the fact.
//!
//! So the mark is only gone when the fact and every copy are: clearing just the copies
//! hides the tag until the next save and leaves achievements locked.

use crate::properties::{self, ContainerEdit, Property, PropertyValue, RootObject, ScalarValue};
use crate::{CoreError, public_field_paths, struct_properties_of_element};

pub(crate) const CLEAR_EDIT: &str = "private.cheatMode.clear";
pub(crate) const FACT_KEY: &str = "CheatMode_Enabled";
const FLAG: &str = "m_CheatMode";
const GAME_STATE: [&str; 3] = ["m_GenericData", "{GameStateDataBase}", "m_GenericData"];

fn segments(path: &[&str]) -> Result<Vec<properties::PathSeg>, CoreError> {
    properties::parse_path(&path.iter().map(ToString::to_string).collect::<Vec<_>>())
}

/// Positions of the cheat fact in the game state's generic data. FName keys compare
/// without case.
fn fact_entries(map: &Property) -> Vec<usize> {
    let PropertyValue::Map { entries, .. } = &map.value else {
        return Vec::new();
    };
    entries
        .iter()
        .enumerate()
        .filter(|(_, (key, _))| {
            matches!(key, PropertyValue::Name(name) | PropertyValue::Str(name)
                if name.eq_ignore_ascii_case(FACT_KEY))
        })
        .map(|(index, _)| index)
        .collect()
}

fn is_set(property: &Property) -> bool {
    matches!(property.value, PropertyValue::Bool(true))
}

/// The map the fact lives in, `None` when the save has none. A part of the way there
/// that exists but could not be decoded is an error: taking it for absent would call
/// the mark gone while the game still finds it.
fn game_state_data(root: &RootObject) -> Result<Option<properties::ResolvedChain<'_>>, CoreError> {
    let unreadable =
        || CoreError::Validation("the save's cheat-mode record cannot be read".to_string());
    let [outer, state, inner] = GAME_STATE;
    let Some(outer) = root
        .properties
        .iter()
        .find(|property| property.name == outer)
    else {
        return Ok(None);
    };
    let PropertyValue::Map { entries, .. } = &outer.value else {
        return Err(unreadable());
    };
    let Some((_, state)) = entries.iter().find(|(key, _)| {
        properties::map_key_to_string(key).is_some_and(|key| format!("{{{key}}}") == state)
    }) else {
        return Ok(None);
    };
    let fields = struct_properties_of_element(state).ok_or_else(unreadable)?;
    let Some(inner) = fields.iter().find(|property| property.name == inner) else {
        return Ok(None);
    };
    if !matches!(inner.value, PropertyValue::Map { .. }) {
        return Err(unreadable());
    }
    properties::resolve_chain(&root.properties, &segments(&GAME_STATE)?).map(Some)
}

/// Whether the mark can be removed, or its absence be proven.
pub(crate) fn clearable(root: &RootObject) -> bool {
    game_state_data(root).is_ok()
}

/// Whether the private payload records that cheat mode was used.
pub(crate) fn recorded(root: &RootObject) -> bool {
    game_state_data(root).is_ok_and(|chain| chain.is_some_and(|chain| holds_fact(chain.target)))
}

fn holds_fact(map: &Property) -> bool {
    let PropertyValue::Map { entries, .. } = &map.value else {
        return false;
    };
    // The game tests the number, not the presence of the entry.
    fact_entries(map)
        .into_iter()
        .any(|index| match &entries[index].1 {
            PropertyValue::Float(value) => *value > 0.0,
            PropertyValue::Double(value) => *value > 0.0,
            _ => true,
        })
}

/// Whether a save's public payload carries the tag.
pub(crate) fn tagged(public_payload: &[u8]) -> bool {
    let Ok(root) = properties::parse_property_list_root(public_payload) else {
        return false;
    };
    public_flags(&root).is_ok_and(|flags| flags.iter().any(is_set))
}

fn public_flags(root: &RootObject) -> Result<Vec<Property>, CoreError> {
    public_field_paths(root, FLAG)
        .into_iter()
        .map(|path| {
            let path = properties::parse_path(&path)?;
            Ok(properties::resolve_chain(&root.properties, &path)?
                .target
                .clone())
        })
        .collect()
}

/// Untag both copies in a save's public payload. Flags are fixed-size, no byte moves.
pub(crate) fn clear_public(public_payload: &mut [u8]) -> Result<(), CoreError> {
    let root = properties::parse_property_list_root(public_payload)?;
    for flag in public_flags(&root)?.iter().filter(|flag| is_set(flag)) {
        properties::patch_scalar(public_payload, flag, ScalarValue::Bool(false))?;
    }
    Ok(())
}

/// Remove the fact from the private payload, and the flag from the profile snapshot
/// stored beside it.
pub(crate) fn clear_private(payload: &mut Vec<u8>) -> Result<(), CoreError> {
    let root = properties::parse_private_root(payload)?;
    let mut patched = payload.clone();

    // In place first: these offsets are only good until bytes move below.
    if let Ok(chain) = properties::resolve_chain(&root.properties, &segments(&["m_Profile", FLAG])?)
    {
        if is_set(chain.target) {
            properties::patch_scalar(&mut patched, chain.target, ScalarValue::Bool(false))?;
        }
    }
    if let Some(chain) = game_state_data(&root)? {
        let entries = fact_entries(chain.target);
        if !entries.is_empty() {
            properties::patch_container(
                &mut patched,
                chain.target,
                &chain.enclosing_size_fields,
                &ContainerEdit::MapRemoveMany(entries),
            )?;
        }
    }

    let proof = properties::parse_private_root(&patched).map_err(|err| {
        CoreError::Validation(format!(
            "clearing cheat mode produced a payload that does not re-parse: {err}"
        ))
    })?;
    if recorded(&proof) {
        return Err(CoreError::Validation(
            "the save still records cheat mode after clearing it".to_string(),
        ));
    }
    *payload = patched;
    Ok(())
}

/// Untag `slot` in `PersistentDataList.sav`, and its profile once no other save of that
/// profile is tagged. A save the list does not know needs nothing.
pub(crate) fn clear_persistent(data: &mut Vec<u8>, slot: &str) -> Result<(), CoreError> {
    let profile_id = {
        let root = crate::parse_profile_file(data)?;
        slots(&root)
            .into_iter()
            .find(|entry| entry.slot == slot)
            .map(|entry| entry.profile_id)
    };
    let Some(profile_id) = profile_id else {
        return Ok(());
    };
    crate::patch_persistent_slot_scalar_if_present(data, slot, FLAG, ScalarValue::Bool(false))?;

    let Some(profile_id) = profile_id else {
        return Ok(());
    };
    let root = crate::parse_profile_file(data)?;
    let another_is_tagged = slots(&root)
        .iter()
        .any(|entry| entry.profile_id == Some(profile_id) && entry.tagged);
    if !another_is_tagged && crate::profile_element(&root, profile_id).is_some() {
        crate::patch_profile_difficulty_bool(data, profile_id, FLAG, false)?;
    }
    if persistent_tagged(data, slot)? {
        return Err(CoreError::Validation(format!(
            "PersistentDataList.sav still tags {slot} after clearing cheat mode"
        )));
    }
    Ok(())
}

/// Whether the load menu's row for `slot` carries the tag.
pub(crate) fn persistent_tagged(data: &[u8], slot: &str) -> Result<bool, CoreError> {
    let root = crate::parse_profile_file(data)?;
    Ok(slots(&root)
        .iter()
        .any(|entry| entry.slot == slot && entry.tagged))
}

struct SlotRow {
    slot: String,
    profile_id: Option<i32>,
    tagged: bool,
}

fn slots(root: &RootObject) -> Vec<SlotRow> {
    let Some((_, map)) = properties::find_property_by_name(root, "m_SavedGamesPublicData") else {
        return Vec::new();
    };
    let PropertyValue::Map { entries, .. } = &map.value else {
        return Vec::new();
    };
    entries
        .iter()
        .filter_map(|(key, value)| {
            let props = struct_properties_of_element(value)?;
            Some(SlotRow {
                slot: properties::map_key_to_string(key)?,
                profile_id: props.iter().find_map(|property| {
                    match (property.name.as_str(), &property.value) {
                        ("m_ProfileId", PropertyValue::Int(id)) => Some(*id),
                        _ => None,
                    }
                }),
                tagged: props
                    .iter()
                    .any(|property| property.name == FLAG && is_set(property)),
            })
        })
        .collect()
}
