import SpineCppLite

/// Animation tracks of one instance: what plays, queued clips and crossfade times.
public struct SpinePlayback {
    let owner: SpineInstance

    private var state: spine_animation_state { owner.stateHandle }
    private var mixes: spine_animation_state_data { owner.stateDataHandle }

    /// Crossfade time used when no time is set for a pair of animations.
    public var defaultMix: Float {
        get { spine_animation_state_data_get_default_mix(mixes) }
        nonmutating set { spine_animation_state_data_set_default_mix(mixes, newValue) }
    }

    public func setMix(from: SpineAnimation, to: SpineAnimation, duration: Float) {
        spine_animation_state_data_set_mix(mixes, from.handle, to.handle, duration)
    }

    /// Replaces whatever plays on the track.
    @discardableResult
    public func play(_ animation: SpineAnimation, track: Int, loop: Bool) -> SpineTrack {
        SpineTrack(owner: owner, handle: spine_animation_state_set_animation(
            state,
            Int32(track),
            animation.handle,
            loop ? 1 : 0
        ))
    }

    /// Queues an animation after the current and queued ones on the track.
    @discardableResult
    public func enqueue(_ animation: SpineAnimation, track: Int, loop: Bool, delay: Float = 0) -> SpineTrack {
        SpineTrack(owner: owner, handle: spine_animation_state_add_animation(
            state,
            Int32(track),
            animation.handle,
            loop ? 1 : 0,
            delay
        ))
    }

    /// Queues a fade back to the setup pose, which then leaves the track empty.
    @discardableResult
    public func enqueueRelease(track: Int, mixDuration: Float, delay: Float = 0) -> SpineTrack {
        SpineTrack(owner: owner, handle: spine_animation_state_add_empty_animation(
            state,
            Int32(track),
            mixDuration,
            delay
        ))
    }

    /// The entry playing on the track, or nil when the track is empty.
    public func current(track: Int) -> SpineTrack? {
        spine_animation_state_get_current(state, Int32(track)).map { SpineTrack(owner: owner, handle: $0) }
    }

    public func stopAll() {
        spine_animation_state_clear_tracks(state)
    }
}

/// One playing or queued animation on a track.
///
/// Valid until the entry finishes and the instance next advances, when the core recycles it.
/// Read it right away rather than keeping it across frames.
public struct SpineTrack {
    let owner: SpineInstance
    let handle: spine_track_entry

    public var animationName: String? {
        spine_track_entry_get_animation(handle)
            .flatMap { spine_animation_get_name($0) }
            .map { String(cString: $0) }
    }

    public var loop: Bool { spine_track_entry_get_loop(handle) != 0 }
    public var animationStart: Float { spine_track_entry_get_animation_start(handle) }
    public var animationEnd: Float { spine_track_entry_get_animation_end(handle) }

    public var trackTime: Float {
        get { spine_track_entry_get_track_time(handle) }
        nonmutating set { spine_track_entry_set_track_time(handle, newValue) }
    }

    public var mixDuration: Float {
        get { spine_track_entry_get_mix_duration(handle) }
        nonmutating set { spine_track_entry_set_mix_duration(handle, newValue) }
    }
}
