-- One hand on the board at a time.
--
-- The partner's played cards, scoring popups and HUD numbers use the same spot
-- as ours. When their hand arrives while ours is still being scored (both
-- playing at will, or the solo test's mirror), it waits here and is replayed
-- once our cards are gone, at the pace it was played.
--
-- Everything that shows or counts their hand goes through the same queue, in
-- order, so their points land with their cards and the blind isn't decided
-- before their hand has been seen. With nothing to wait for, messages pass
-- straight through, as they arrive.

COOP.STAGE = COOP.STAGE or {}
local ST = COOP.STAGE

-- 'show': keeps its timing in a replay; 'data': delivered without a pause
local KIND = {
	play = 'show', scoring = 'show', step = 'show', live = 'show', score = 'show', discard = 'show',
	state = 'data', ready_blind = 'data',
}
local MAX_GAP = 1 -- longest pause kept between two messages of a replay
local CLICK_GRACE = 1 -- our hand counts as started this long before the game shows it

function ST.clear()
	ST.queue = {}
	ST.clock = nil -- when the last message was due; nil: replay not started
	ST.last_at = nil -- when that message was originally sent or received
	ST.own_at = nil
end
ST.clear()

local function now()
	return G.TIMERS.REAL
end

-- we pressed Play: the cards only leave our hand a few frames later
function ST.own_hand_started()
	ST.own_at = now()
end

local function own_hand_on_board()
	return G.STATE == G.STATES.HAND_PLAYED or (G.play and G.play.cards and #G.play.cards > 0)
		or (ST.own_at and now() - ST.own_at < CLICK_GRACE) or false
end

-- nothing to show or wait for: the blind is over, or The Fog hides their board
local function no_show()
	return not (G.GAME and G.GAME.blind and G.GAME.blind.in_blind)
		or G.STATE == G.STATES.NEW_ROUND or G.STATE == G.STATES.GAME_OVER
		or (COOP.boss_is and COOP.boss_is('bl_coop_fog')) or false
end

-- a partner hand is waiting to be shown
function ST.has_hand()
	for _, msg in ipairs(ST.queue) do
		if msg.name == 'play' then
			return true
		end
	end
	return false
end

-- true: kept for later. msg.at is set when it was recorded earlier (solo test).
function ST.hold(msg)
	if not KIND[msg.name] then
		return false
	end
	if #ST.queue == 0 and not msg.at and (no_show() or not own_hand_on_board())
		and not (msg.name == 'play' and COOP.PV.on_board()) then
		return false
	end
	msg.at = msg.at or now()
	ST.queue[#ST.queue + 1] = msg
	return true
end

-- Skip the show, keep what counts (score, hands, their cards).
function ST.flush()
	local queue = ST.queue
	ST.queue, ST.clock, ST.last_at = {}, nil, nil
	for _, msg in ipairs(queue) do
		if msg.name == 'play' then
			COOP.SYN.on_partner_play(msg.params.cards)
		elseif msg.name == 'score' or KIND[msg.name] == 'data' then
			COOP.deliver(msg)
		end
	end
end

-- Hands waiting behind the first one: replay faster to catch up.
local function speed()
	local hands = 0
	for _, msg in ipairs(ST.queue) do
		if msg.name == 'score' then
			hands = hands + 1
		end
	end
	return math.max(1, hands)
end

-- Game:update, before new messages are handled
function ST.update()
	if #ST.queue == 0 then
		ST.clock, ST.last_at = nil, nil
		return
	end
	if no_show() then
		return ST.flush()
	end
	-- start (and go on) only with our own hand gone and new cards drawn
	if own_hand_on_board() or G.STATE ~= G.STATES.SELECTING_HAND or G.CONTROLLER.locked or G.SETTINGS.paused then
		ST.clock = nil
		return
	end
	local rate = speed()
	while ST.queue[1] do
		local msg = ST.queue[1]
		if msg.name == 'play' and COOP.PV.on_board() then
			ST.clock = nil
			return -- their previous hand is still leaving
		end
		local due = ST.clock or now()
		if ST.clock and KIND[msg.name] == 'show' then
			due = due + math.min(math.max(msg.at - (ST.last_at or msg.at), 0), MAX_GAP) / rate
		end
		if due > now() then
			return
		end
		ST.clock, ST.last_at = due, msg.at
		table.remove(ST.queue, 1)
		COOP.deliver(msg)
	end
end
