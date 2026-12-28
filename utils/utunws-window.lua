-- wssize_compensate waits for SYN+ACK to learn whether the server scales the window.
-- Incoming packets do not come through utun, and video servers always do scale.
function wssize_known_scaling(ctx, desync)
	local state = desync.track and desync.track.lua_state.wssize_compensate
	if state then state.scaling = true end
end
