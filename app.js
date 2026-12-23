const Vogyr = (function () {

    const DEFAULT_AVATAR = 'data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxMDAgMTAwIj48cmVjdCB3aWR0aD0iMTAwIiBoZWlnaHQ9IjEwMCIgcng9IjUwIiBmaWxsPSIjZTRlNGU3Ii8+PGNpcmNsZSBjeD0iNTAiIGN5PSI0MCIgcj0iMTYiIGZpbGw9IiNhMWExYWEiLz48cGF0aCBkPSJNMjIgODJjMC0xNiAxMi41LTI4IDI4LTI4czI4IDEyIDI4IDI4IiBmaWxsPSIjYTExYWFhIi8+PC9zdmc+';

    // Columns safe to expose to authenticated clients. Phone columns
    // (users.phone, rides.driver_phone, requests.rider_phone) are NOT
    // selectable; phones are read through vogyr_my_phone() and
    // vogyr_get_request_contact().
    const USER_SAFE_COLUMNS = 'id, fullName, email, role, address, club, avatar, vehicle, preferences, team';
    const RIDE_SAFE_COLUMNS = 'id, driver_id, driver_name, driver_avatar, start_location, destination, date, time, seats, seats_available, club, vehicle_info, created_at, team, status';
    const REQUEST_SAFE_COLUMNS = 'id, ride_id, driver_id, rider_id, rider_name, rider_avatar, pickup_location, message, status, created_at, parent_approval_status, parent_approved_at, rider_count';

    function escapeHtml(str) {
        if (str === null || str === undefined) return '';
        return String(str)
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;')
            .replace(/'/g, '&#39;');
    }

    async function _getMyPhone() {
        try {
            const { data } = await supabaseClient.rpc('vogyr_my_phone');
            return typeof data === 'string' ? data : '';
        } catch (_) {
            return '';
        }
    }

    async function getCurrentUser() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return null;

        const { data: session } = await supabaseClient.auth.getSession();
        const isGoogleUser = user.app_metadata && user.app_metadata.provider === 'google';
        void session;

        const { data, error } = await supabaseClient
            .from('users')
            .select(USER_SAFE_COLUMNS)
            .eq('id', user.id)
            .single();

        if (error || !data) {
            if (!isGoogleUser) return null;
            const profile = await upsertGoogleUser(user);
            if (profile) profile.phone = await _getMyPhone();
            return profile;
        }

        data.phone = await _getMyPhone();
        return data;
    }

    async function upsertGoogleUser(user) {
        const fullName = user.user_metadata?.full_name || user.email?.split('@')[0] || 'User';
        const avatar = user.user_metadata?.avatar_url || user.user_metadata?.picture || '';

        // The auth.users trigger normally creates the profile. Only insert
        // when it is missing; never overwrite an existing role/profile.
        const { data: existing } = await supabaseClient
            .from('users')
            .select(USER_SAFE_COLUMNS)
            .eq('id', user.id)
            .maybeSingle();
        if (existing) return existing;

        const { data, error } = await supabaseClient
            .from('users')
            .insert({
                id: user.id,
                email: user.email,
                fullName: fullName,
                avatar: avatar,
                phone: '',
                address: '',
                club: '',
                role: 'parent',
                vehicle: null,
                preferences: { maxDistance: 10, timeFlexibility: 15 }
            })
            .select(USER_SAFE_COLUMNS)
            .single();

        if (error) {
            console.error('[Vogyr] upsertGoogleUser failed:', error);
            return null;
        }
        return data;
    }

    async function signInWithGoogle() {
        const { data, error } = await supabaseClient.auth.signInWithOAuth({
            provider: 'google',
            options: {
                redirectTo: window.location.origin + '/setup.html'
            }
        });
        if (error) return { success: false, message: error.message };
        return { success: true, url: data.url };
    }

    async function handleGoogleCallback() {
        const { data: { session }, error } = await supabaseClient.auth.getSession();
        if (error || !session) return null;

        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return null;

        return await upsertGoogleUser(user);
    }

    async function register(fullName, email, password, role) {
        // SECURITY: never allow self-registration as admin/coach.
        // Admin/coach promotion happens only via setUserRole (admin-only)
        // or claimAdmin RPC with a server-side invite code.
        const ALLOWED_SELF_ROLES = ['parent', 'rider'];
        const safeRole = ALLOWED_SELF_ROLES.includes(role) ? role : 'parent';
        let data, error;
        for (let attempt = 0; attempt < 3; attempt++) {
            ({ data, error } = await supabaseClient.auth.signUp({
                email,
                password,
                options: {
                    data: {
                        full_name: fullName,
                        role: safeRole
                    }
                }
            }));
            if (!error) break;
            const msg = (error.message || '').toLowerCase();
            const isRateLimit = msg.includes('rate limit') || msg.includes('rate_limit') || error.status === 429;
            if (!isRateLimit || attempt === 2) {
                return { success: false, message: error.message };
            }
            await new Promise(r => setTimeout(r, 2000 * (attempt + 1)));
        }
        if (error) return { success: false, message: error.message };

        if (!data.user) {
            return { success: false, message: 'Sign-up failed: no user returned.' };
        }

        // Profile row is created automatically by a DB trigger on auth.users.
        // No manual insert needed.

        return {
            success: true,
            user: data.user,
            requiresEmailConfirmation: !data.session,
            session: data.session || null
        };
    }

    async function login(email, password) {
        const { data, error } = await supabaseClient.auth.signInWithPassword({ email, password });
        if (error) return { success: false, message: error.message };
        return { success: true, user: data.user };
    }

    async function logout() {
        await supabaseClient.auth.signOut();
        window.location.href = 'welcome.html';
    }

    async function updateProfile(profileData) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Not authenticated.' };

        // SECURITY: strip privileged role escalation.
        // Self-service may only set parent/rider/driver. Coach/admin
        // promotion must go through setUserRole (admin-only, RLS-enforced).
        const safeData = { ...(profileData || {}) };
        if (safeData.role === 'admin' || safeData.role === 'coach') {
            delete safeData.role;
        }
        // Never allow changing id/email via profile update.
        delete safeData.id;
        delete safeData.email;

        const { error } = await supabaseClient
            .from('users')
            .update(safeData)
            .eq('id', user.id);

        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function canOfferRide() {
        const { data, error } = await supabaseClient.rpc('vogyr_can_offer_ride');
        return !error && data === true;
    }

    async function offerRide(rideData) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Please log in to offer a ride.' };
        if (!(await canOfferRide())) {
            return { success: false, message: 'Driver access requires age 18+ and administrator-approved date-of-birth, licence, and insurance verification.' };
        }

        const { data: currentUser } = await supabaseClient
            .from('users')
            .select(USER_SAFE_COLUMNS)
            .eq('id', user.id)
            .single();
        if (!currentUser) return { success: false, message: 'Profile not found. Please complete setup.' };

        const vehicleInfo = rideData.vehicleInfo ||
            (currentUser.vehicle
                ? `${currentUser.vehicle.color} ${currentUser.vehicle.make} ${currentUser.vehicle.model}`
                : 'Private Car');

        const { data, error } = await supabaseClient.from('rides').insert({
            driver_id: user.id,
            driver_name: currentUser.fullName,
            driver_avatar: currentUser.avatar || '',
            start_location: rideData.startLocation,
            destination: rideData.destination,
            date: rideData.date,
            time: rideData.time,
            seats: parseInt(rideData.seats),
            seats_available: parseInt(rideData.seats),
            club: rideData.club || currentUser.club || '',
            team: rideData.team || currentUser.team || '',
            vehicle_info: vehicleInfo
        }).select(RIDE_SAFE_COLUMNS).single();

        if (error) return { success: false, message: error.message };
        return { success: true, ride: data };
    }

    // ── Trust-based visibility helpers ──────────────────────────

    async function _getUntrustedDriverIds() {
        try {
            const { data } = await supabaseClient
                .from('user_trust_scores')
                .select('user_id')
                .in('trust_level', ['untrusted', 'flagged']);
            return new Set((data || []).map(r => r.user_id));
        } catch (err) {
            return new Set();
        }
    }

    async function _filterVisibleRides(rides) {
        const blocked = await _getUntrustedDriverIds();
        return (rides || []).filter(r => !blocked.has(r.driver_id));
    }

    async function _filterVisibleRequests(requests) {
        const blocked = await _getUntrustedDriverIds();
        return (requests || []).filter(r => !blocked.has(r.rider_id) && !blocked.has(r.driver_id));
    }

    async function findRides(searchParams) {
        const { data: { user } } = await supabaseClient.auth.getUser();

        let query = supabaseClient
            .from('rides')
            .select(RIDE_SAFE_COLUMNS)
            .gt('seats_available', 0)
            .or('status.is.null,status.neq.cancelled');

        if (searchParams.date) query = query.eq('date', searchParams.date);
        if (searchParams.destination) query = query.ilike('destination', `%${searchParams.destination}%`);
        if (searchParams.club && searchParams.club !== 'Any') {
            query = query.ilike('club', `%${searchParams.club}%`);
        }
        if (searchParams.team) {
            query = query.ilike('team', `%${searchParams.team}%`);
        }
        if (user) query = query.neq('driver_id', user.id);

        const { data, error } = await query;
        if (error) return [];
        return await _filterVisibleRides(data);
    }

    async function getAllRides() {
        const { data } = await supabaseClient.from('rides').select(RIDE_SAFE_COLUMNS);
        return await _filterVisibleRides(data);
    }

    async function getAllRequests() {
        const { data } = await supabaseClient.from('requests').select(REQUEST_SAFE_COLUMNS);
        return await _filterVisibleRequests(data);
    }

    async function requestRide(rideId, pickupLocation, message, options) {
        const currentUser = await getCurrentUser();
        if (!currentUser) return { success: false, message: 'Please log in to request a ride.' };

        const opts = options || {};
        const isMinor = !!opts.isMinor;
        const riderCount = Math.max(1, parseInt(opts.riderCount, 10) || 1);

        const { data: ride } = await supabaseClient
            .from('rides')
            .select(RIDE_SAFE_COLUMNS)
            .eq('id', rideId)
            .single();

        if (!ride) return { success: false, message: 'Ride not found.' };

        if (ride.driver_id === currentUser.id) {
            return { success: false, message: 'You cannot request a seat on your own ride.' };
        }

        const { data: existing } = await supabaseClient
            .from('requests')
            .select('id')
            .eq('ride_id', rideId)
            .eq('rider_id', currentUser.id)
            .eq('status', 'pending')
            .maybeSingle();

        if (existing) return { success: false, message: 'You have already requested a match for this ride.' };

        const { data, error } = await supabaseClient.from('requests').insert({
            ride_id: rideId,
            driver_id: ride.driver_id,
            rider_id: currentUser.id,
            rider_name: currentUser.fullName,
            rider_avatar: currentUser.avatar || '',
            pickup_location: pickupLocation,
            message: message || '',
            status: 'pending',
            rider_count: riderCount,
            parent_approval_status: isMinor ? 'pending' : 'not_required'
        }).select(REQUEST_SAFE_COLUMNS).single();

        if (error) return { success: false, message: error.message };

        addNotification(ride.driver_id, 'request', `${currentUser.fullName} requested a ride to ${ride.destination}`, data.id);

        // Academy: mark attendance pending and notify coaches there is no driver yet
        _syncAttendanceFromRequest(data.id, 'pending');
        _notifyCoaches(ride.club || currentUser.club || '', 'ride_needed', `${currentUser.fullName} needs a ride to ${ride.destination} on ${ride.date} — awaiting a driver.`, data.id);

        return { success: true, request: data };
    }

    async function approveRideRequest(requestId, approved) {
        const currentUser = await getCurrentUser();
        if (!currentUser) return { success: false, message: 'Please log in.' };

        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_parent_approval', {
                req_id: requestId,
                approved: !!approved
            });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) {
                return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            }
            return { success: true, parentApprovalStatus: approved ? 'approved' : 'denied' };
        } catch (err) {
            return { success: false, message: err.message || 'Could not update approval.' };
        }
    }

    async function linkGuardian(playerUserId, guardianUserId) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Club staff only.' };
        const { data, error } = await supabaseClient.rpc('vogyr_link_guardian', {
            p_player_user_id: playerUserId,
            p_guardian_user_id: guardianUserId
        });
        if (error) return { success: false, message: error.message };
        return { success: data === true };
    }

    async function unlinkGuardian(playerUserId, guardianUserId) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Club staff only.' };
        const { data, error } = await supabaseClient.rpc('vogyr_unlink_guardian', {
            p_player_user_id: playerUserId,
            p_guardian_user_id: guardianUserId
        });
        if (error) return { success: false, message: error.message };
        return { success: data === true };
    }

    async function acceptRequest(requestId) {
        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_accept_request', { req_id: requestId });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) {
                return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            }
            const needsApproval = rpcData.parent_approval === 'pending';
            const attResult = await _syncAttendanceFromRequest(requestId, 'attending');
            if (attResult.changed) {
                _notifyCoaches(attResult.club || '', 'attendance', `${attResult.playerName || 'A player'} confirmed attendance for ${attResult.practiceTitle || 'practice'} via an accepted ride.`, requestId);
            }
            return { success: true, needsParentApproval: needsApproval };
        } catch (err) {
            return { success: false, message: err.message || 'Could not accept request.' };
        }
    }

    async function declineRequest(requestId) {
        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_decline_request', { req_id: requestId });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) {
                return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            }
            await _syncAttendanceFromRequest(requestId, 'pending');
            return { success: true };
        } catch (err) {
            return { success: false, message: err.message || 'Could not decline request.' };
        }
    }

    async function getMyOffers() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];
        const { data } = await supabaseClient
            .from('rides')
            .select(RIDE_SAFE_COLUMNS)
            .eq('driver_id', user.id);
        return data || [];
    }

    function _normalizeRideDetails(ride) {
        if (!ride) return { destination: 'Unknown', date: 'N/A', time: 'N/A', driverName: 'N/A', driverAvatar: '', vehicleInfo: 'Private Car', club: '' };
        return {
            ...ride,
            driverName: ride.driver_name || 'N/A',
            driverAvatar: ride.driver_avatar || '',
            vehicleInfo: ride.vehicle_info || 'Private Car',
            club: ride.club || '',
            startLocation: ride.start_location || '',
            pickupLocation: ride.pickup_location || '',
            destination: ride.destination || 'Unknown',
            date: ride.date || 'N/A',
            time: ride.time || 'N/A',
            riderName: ride.rider_name || '',
            riderAvatar: ride.rider_avatar || ''
        };
    }

    async function getMyRequests() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];
        const { data } = await supabaseClient
            .from('requests')
            .select(`${REQUEST_SAFE_COLUMNS}, rides(${RIDE_SAFE_COLUMNS})`)
            .eq('rider_id', user.id);

        return (data || []).map(req => ({
            ...req,
            rideDetails: _normalizeRideDetails(req.rides)
        }));
    }

    async function getIncomingRequests() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];
        const { data } = await supabaseClient
            .from('requests')
            .select(`${REQUEST_SAFE_COLUMNS}, rides(${RIDE_SAFE_COLUMNS})`)
            .eq('driver_id', user.id)
            .eq('status', 'pending');

        return (data || []).map(req => ({
            ...req,
            rideDetails: _normalizeRideDetails(req.rides)
        }));
    }

    async function getMessages(requestId) {
        const { data, error } = await supabaseClient
            .from('messages')
            .select('*')
            .eq('request_id', requestId)
            .order('created_at', { ascending: true });
        if (error) {
            console.error('[Vogyr] getMessages failed:', error);
            return [];
        }
        return data || [];
    }

    async function sendMessage(requestId, body) {
        const trimmed = (body || '').trim();
        if (!trimmed) return { success: false, message: 'Message cannot be empty.' };

        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Not authenticated.' };

        const { data: req, error: reqErr } = await supabaseClient
            .from('requests')
            .select('rider_id, driver_id')
            .eq('id', requestId)
            .single();

        if (reqErr || !req) return { success: false, message: 'Request not found.' };
        if (req.rider_id !== user.id && req.driver_id !== user.id) {
            return { success: false, message: 'You are not a participant in this conversation.' };
        }

        const { error } = await supabaseClient.from('messages').insert({
            request_id: requestId,
            sender_id: user.id,
            body: trimmed
        });

        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    function subscribeToMessages(requestId, onMessage) {
        return supabaseClient
            .channel(`chat-${requestId}`)
            .on('postgres_changes',
                { event: 'INSERT', schema: 'public', table: 'messages', filter: `request_id=eq.${requestId}` },
                (payload) => {
                    if (typeof onMessage === 'function') onMessage(payload.new);
                }
            )
            .subscribe();
    }

    function unsubscribeFromMessages(channel) {
        if (channel) supabaseClient.removeChannel(channel);
    }

    function subscribeToRequests(onChange) {
        return supabaseClient
            .channel('requests-realtime')
            .on('postgres_changes',
                { event: '*', schema: 'public', table: 'requests' },
                (payload) => {
                    if (typeof onChange === 'function') onChange(payload);
                }
            )
            .subscribe();
    }

    function unsubscribeFromRequests(channel) {
        if (channel) supabaseClient.removeChannel(channel);
    }

    function subscribeToNotifications(onChange) {
        return supabaseClient
            .channel('notifications-realtime')
            .on('postgres_changes',
                { event: '*', schema: 'public', table: 'notifications' },
                (payload) => {
                    if (typeof onChange === 'function') onChange(payload);
                }
            )
            .subscribe();
    }

    function unsubscribeFromNotifications(channel) {
        if (channel) supabaseClient.removeChannel(channel);
    }

    function subscribeToRides(onChange) {
        return supabaseClient
            .channel('rides-realtime')
            .on('postgres_changes',
                { event: '*', schema: 'public', table: 'rides' },
                (payload) => {
                    if (typeof onChange === 'function') onChange(payload);
                }
            )
            .subscribe();
    }

    function unsubscribeFromRides(channel) {
        if (channel) supabaseClient.removeChannel(channel);
    }

    async function getNotifications() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];
        const { data } = await supabaseClient
            .from('notifications')
            .select('*')
            .eq('user_id', user.id)
            .order('created_at', { ascending: false });
        return data || [];
    }

    async function markNotificationsRead() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return;
        await supabaseClient
            .from('notifications')
            .update({ read: true })
            .eq('user_id', user.id)
            .eq('read', false);
    }

    async function addNotification(userId, type, message, referenceId = null) {
        try {
            const { error: rpcErr } = await supabaseClient.rpc('vogyr_notify', {
                target_id: userId,
                ntype: type,
                nmessage: message,
                ref_id: referenceId
            });
            if (rpcErr) console.warn('addNotification failed:', rpcErr.message);
        } catch (err) {
            console.warn('addNotification failed:', err);
        }
    }

    // Contact phones are only returned by the server after BOTH gates pass:
    // request.status = 'accepted' AND parent_approval_status IN ('approved','not_required').
    async function getRequestContact(requestId) {
        try {
            const { data, error } = await supabaseClient.rpc('vogyr_get_request_contact', { p_request_id: requestId });
            if (error) return { ok: false, error: error.message };
            return data || { ok: false, error: 'Could not load contact details.' };
        } catch (err) {
            return { ok: false, error: err.message || 'Could not load contact details.' };
        }
    }

    async function findSmartMatches() {
        const currentUser = await getCurrentUser();
        if (!currentUser) return [];

        if (currentUser.role === 'rider' || currentUser.role === 'parent') {
            let ridesQuery = supabaseClient
                .from('rides')
                .select(RIDE_SAFE_COLUMNS)
                .gt('seats_available', 0)
                .neq('driver_id', currentUser.id)
                .or('status.is.null,status.neq.cancelled');

            if (currentUser.club) {
                ridesQuery = ridesQuery.ilike('club', `%${currentUser.club}%`);
            }

            const { data: rides } = await ridesQuery.limit(3);

            if (!rides) return [];

            const { data: pendingRequests } = await supabaseClient
                .from('requests')
                .select('ride_id')
                .eq('rider_id', currentUser.id)
                .eq('status', 'pending');

            const pendingIds = new Set((pendingRequests || []).map(r => r.ride_id));
            const visibleRides = await _filterVisibleRides(rides);
            return visibleRides.filter(r => !pendingIds.has(r.id));
        }

        if (currentUser.role === 'driver' || currentUser.role === 'coach') {
            const { data: requests } = await supabaseClient
                .from('requests')
                .select(`${REQUEST_SAFE_COLUMNS}, rides(${RIDE_SAFE_COLUMNS})`)
                .eq('status', 'pending')
                .eq('driver_id', currentUser.id)
                .limit(3);
            return (requests || []).map(req => ({
                ...req,
                rideDetails: req.rides || { destination: 'Unknown', date: 'N/A', time: 'N/A' }
            }));
        }

        return [];
    }

    async function findSquadRides(team) {
        let query = supabaseClient
            .from('rides')
            .select(RIDE_SAFE_COLUMNS)
            .gt('seats_available', 0)
            .or('status.is.null,status.neq.cancelled');

        if (team && team !== 'Any') {
            query = query.ilike('team', `%${team}%`);
        }

        const { data, error } = await query;
        if (error) return [];
        return await _filterVisibleRides(data);
    }
    // ============================================================
    // YOUTH-SAFETY FEATURE SET
    // ============================================================

    // ── Driver verification ────────────────────────────────────

    async function getMyVerification() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return null;
        const { data, error } = await supabaseClient
            .from('driver_verifications')
            .select('*')
            .eq('user_id', user.id)
            .maybeSingle();
        if (error || !data) return null;
        return data;
    }

    async function submitVerification(v) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Not authenticated.' };

        const { data: existing } = await supabaseClient
            .from('driver_verifications')
            .select('status')
            .eq('user_id', user.id)
            .maybeSingle();

        const status = existing && existing.status === 'verified' ? 'verified' : 'pending';

        const { data, error } = await supabaseClient
            .from('driver_verifications')
            .upsert({
                user_id: user.id,
                date_of_birth: v.dateOfBirth || null,
                full_legal_name: v.fullLegalName || '',
                license_number: v.licenseNumber || '',
                license_state: v.licenseState || '',
                license_expiry: v.licenseExpiry || null,
                insurance_provider: v.insuranceProvider || '',
                insurance_policy_number: v.insurancePolicyNumber || '',
                insurance_expiry: v.insuranceExpiry || null,
                vehicle_make_model: v.vehicleMakeModel || '',
                vehicle_plate: v.vehiclePlate || '',
                background_consent: !!v.backgroundConsent,
                status: status,
                updated_at: new Date().toISOString()
            }, { onConflict: 'user_id' })
            .select()
            .single();

        if (error) return { success: false, message: error.message };
        return { success: true, verification: data };
    }

    function maskSensitive(value) {
        if (!value) return '';
        const s = String(value);
        if (s.length <= 4) return '••••';
        return '••••' + s.slice(-4);
    }

    async function getVerificationSummary(userId) {
        if (!userId) return null;
        const { data, error } = await supabaseClient
            .from('driver_verifications')
            .select('status, verified_at, license_state, insurance_provider, vehicle_make_model, vehicle_plate')
            .eq('user_id', userId)
            .maybeSingle();
        if (error || !data) return null;
        return data;
    }

    async function getVerifiedDriverIds() {
        try {
            const { data, error } = await supabaseClient.rpc('vogyr_get_verified_drivers');
            if (error || !data) return new Set();
            return new Set(data.map(d => d.user_id));
        } catch (_) {
            return new Set();
        }
    }

    // ── Trips & live status ────────────────────────────────────

    async function getTripByRide(rideId) {
        const { data, error } = await supabaseClient
            .from('trips')
            .select('*')
            .eq('ride_id', rideId)
            .maybeSingle();
        if (error || !data) return null;
        return data;
    }

    async function getOrCreateTrip(rideId) {
        const existing = await getTripByRide(rideId);
        if (existing) return existing;

        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return null;

        const { data: ride } = await supabaseClient
            .from('rides')
            .select('driver_id')
            .eq('id', rideId)
            .single();
        if (!ride || ride.driver_id !== user.id) return null;

        const { data, error } = await supabaseClient
            .from('trips')
            .insert({ ride_id: rideId, driver_id: user.id, status: 'scheduled' })
            .select()
            .single();

        if (error) return null;
        return data;
    }

    async function startTrip(rideId) {
        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_trip_transition', { p_ride_id: rideId, to_status: 'en_route' });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            return { success: true, tripId: rpcData.trip_id };
        } catch (err) {
            return { success: false, message: err.message || 'Could not start trip.' };
        }
    }

    async function markTripArrived(rideId) {
        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_trip_transition', { p_ride_id: rideId, to_status: 'arrived' });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            return { success: true, tripId: rpcData.trip_id };
        } catch (err) {
            return { success: false, message: err.message || 'Could not update trip.' };
        }
    }

    async function completeTrip(rideId) {
        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_trip_transition', { p_ride_id: rideId, to_status: 'completed' });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            return { success: true, tripId: rpcData.trip_id };
        } catch (err) {
            return { success: false, message: err.message || 'Could not complete trip.' };
        }
    }

    async function cancelTrip(rideId) {
        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_trip_transition', { p_ride_id: rideId, to_status: 'cancelled' });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            const { data: ride } = await supabaseClient
                .from('rides')
                .select('club, destination, date, driver_name')
                .eq('id', rideId)
                .single();
            if (ride) {
                _notifyCoaches(ride.club || '', 'ride_cancelled', `Driver ${ride.driver_name} cancelled the ride to ${ride.destination} on ${ride.date}.`, rideId);
            }
            return { success: true, tripId: rpcData.trip_id };
        } catch (err) {
            return { success: false, message: err.message || 'Could not cancel trip.' };
        }
    }

    async function getActiveTrips() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];

        const { data: trips } = await supabaseClient
            .from('trips')
            .select(`*, rides(${RIDE_SAFE_COLUMNS})`)
            .in('status', ['scheduled', 'en_route', 'arrived']);

        const active = (trips || []).filter(t => {
            if (!t.rides) return false;
            if (t.driver_id === user.id) return true;
            return t.rides.driver_id !== user.id;
        });

        const enriched = [];
        for (const trip of active) {
            const { data: requests } = await supabaseClient
                .from('requests')
                .select('rider_id')
                .eq('ride_id', trip.ride_id)
                .eq('status', 'accepted');
            const isRider = (requests || []).some(r => r.rider_id === user.id);
            if (isRider || trip.driver_id === user.id) enriched.push(trip);
        }
        return enriched;
    }

    async function logTripEvent(tripId, eventType, eventStage, location) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Not authenticated.' };

        const { data: profile } = await supabaseClient
            .from('users')
            .select('fullName')
            .eq('id', user.id)
            .single();

        const { error } = await supabaseClient.from('trip_events').insert({
            trip_id: tripId,
            user_id: user.id,
            participant_name: (profile && profile.fullName) || 'Participant',
            event_type: eventType,
            event_stage: eventStage,
            location: location || ''
        });

        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function getTripEvents(tripId) {
        const { data, error } = await supabaseClient
            .from('trip_events')
            .select('*')
            .eq('trip_id', tripId)
            .order('created_at', { ascending: true });
        if (error) return [];
        return data || [];
    }

    function subscribeToTrips(onChange) {
        return supabaseClient
            .channel('trips-realtime')
            .on('postgres_changes',
                { event: '*', schema: 'public', table: 'trips' },
                (payload) => {
                    if (typeof onChange === 'function') onChange(payload);
                }
            )
            .subscribe();
    }

    function unsubscribeFromTrips(channel) {
        if (channel) supabaseClient.removeChannel(channel);
    }

    function subscribeToTripEvents(tripId, onChange) {
        return supabaseClient
            .channel(`trip-events-${tripId}`)
            .on('postgres_changes',
                { event: 'INSERT', schema: 'public', table: 'trip_events', filter: `trip_id=eq.${tripId}` },
                (payload) => {
                    if (typeof onChange === 'function') onChange(payload.new);
                }
            )
            .subscribe();
    }

    function unsubscribeFromTripEvents(channel) {
        if (channel) supabaseClient.removeChannel(channel);
    }

    // ── Trusted contacts ──────────────────────────────────────

    async function getTrustedContacts() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];
        const { data, error } = await supabaseClient
            .from('trusted_contacts')
            .select('*')
            .eq('user_id', user.id)
            .order('created_at', { ascending: true });
        if (error) return [];
        return data || [];
    }

    async function addTrustedContact(name, phone, relationship) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Not authenticated.' };

        const { error } = await supabaseClient.from('trusted_contacts').insert({
            user_id: user.id,
            name: name,
            phone: phone,
            relationship: relationship || ''
        });

        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function removeTrustedContact(id) {
        const { error } = await supabaseClient.from('trusted_contacts').delete().eq('id', id);
        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    // ── Reports ───────────────────────────────────────────────

    async function submitReport(report) {
        const currentUser = await getCurrentUser();
        if (!currentUser) return { success: false, message: 'Please log in.' };

        const { data, error } = await supabaseClient.from('reports').insert({
            reporter_id: currentUser.id,
            reporter_name: currentUser.fullName,
            subject_id: report.subjectId || null,
            subject_name: report.subjectName || '',
            ride_id: report.rideId || null,
            category: report.category,
            description: report.description
        }).select().single();

        if (error) return { success: false, message: error.message };
        return { success: true, report: data };
    }

    async function getMyReports() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];
        const { data } = await supabaseClient
            .from('reports')
            .select('*')
            .eq('reporter_id', user.id)
            .order('created_at', { ascending: false });
        return data || [];
    }

    // ============================================================
    // USER TRUST SCORING SYSTEM
    // ============================================================

    async function getMyTrustScore() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return null;
        const { data, error } = await supabaseClient
            .from('user_trust_scores')
            .select('*')
            .eq('user_id', user.id)
            .maybeSingle();
        if (error || !data) return null;
        return data;
    }

    async function getTrustScore(userId) {
        if (!userId) return null;
        const { data, error } = await supabaseClient
            .from('user_trust_scores')
            .select('user_id, trust_level, trust_score, email_verified, phone_verified, profile_complete, id_document_uploaded, id_document_verified, admin_review_status, flagged_reasons, verified_at')
            .eq('user_id', userId)
            .maybeSingle();
        if (error || !data) return null;
        return data;
    }

    async function calculateTrustScore(userId) {
        if (!userId) return { success: false, message: 'No user specified.' };

        try {
            const { data, error } = await supabaseClient.rpc('vogyr_recalculate_trust', { target_user_id: userId });
            if (error) return { success: false, message: error.message };
            if (!data || !data.ok) return { success: false, message: (data && data.error) || 'Could not calculate trust score.' };

            if (data.trustLevel === 'untrusted' || data.trustLevel === 'flagged') {
                await _notifyAdminsOfFlaggedUser(userId, data.trustLevel, data.score);
            }
            return { success: true, score: data.score, trustLevel: data.trustLevel };
        } catch (err) {
            return { success: false, message: err.message || 'Could not calculate trust score.' };
        }
    }

    async function _notifyAdminsOfFlaggedUser(userId, trustLevel, score) {
        try {
            const { data: profile } = await supabaseClient
                .from('users')
                .select('fullName, club')
                .eq('id', userId)
                .single();
            if (!profile) return;

            const reason = trustLevel === 'flagged' ? 'flagged by admin' : 'low trust score';
            const message = `${profile.fullName} has been ${reason}. Trust score: ${score}/100. Review in the admin dashboard.`;

            const { data: admins } = await supabaseClient
                .from('users')
                .select('id')
                .eq('role', 'admin')
                .eq('club', profile.club || '');

            for (const admin of (admins || [])) {
                await addNotification(admin.id, 'trust_alert', message, null);
            }
        } catch (err) {
            console.warn('notifyAdminsOfFlaggedUser failed:', err);
        }
    }

    async function updateTrustScoreManual(userId, trustLevel, adminNote, adminReviewStatus) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Not authenticated.' };

        const { data: profile } = await supabaseClient
            .from('users')
            .select('role')
            .eq('id', user.id)
            .single();
        if (!profile || profile.role !== 'admin') {
            return { success: false, message: 'Only admins can manually update trust scores.' };
        }

        const updateData = {
            updated_at: new Date().toISOString()
        };
        if (trustLevel) updateData.trust_level = trustLevel;
        if (adminNote !== undefined) updateData.admin_note = adminNote;
        if (adminReviewStatus) updateData.admin_review_status = adminReviewStatus;

        const { error } = await supabaseClient
            .from('user_trust_scores')
            .update(updateData)
            .eq('user_id', userId);
        if (error) return { success: false, message: error.message };

        return { success: true };
    }

    async function uploadVerificationDoc(docType, fileUrl, fileName) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Not authenticated.' };

        try {
            const { data, error } = await supabaseClient.rpc('vogyr_upload_verification_doc', {
                p_doc_type: docType,
                p_file_url: fileUrl,
                p_file_name: fileName || ''
            });
            if (error) return { success: false, message: error.message };
            if (!data || !data.ok) return { success: false, message: (data && data.error) || 'Upload failed.' };

            return {
                success: true,
                doc: {
                    id: data.doc_id,
                    user_id: user.id,
                    doc_type: docType,
                    file_url: fileUrl,
                    file_name: fileName || '',
                    review_status: 'pending'
                },
                trustScore: data
            };
        } catch (err) {
            return { success: false, message: err.message || 'Upload failed.' };
        }
    }

    async function getMyVerificationDocs() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];
        const { data } = await supabaseClient
            .from('verification_docs')
            .select('*')
            .eq('user_id', user.id)
            .order('uploaded_at', { ascending: false });
        return data || [];
    }

    async function getPendingVerifications() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];

        const { data: profile } = await supabaseClient
            .from('users')
            .select('role, club')
            .eq('id', user.id)
            .single();
        if (!profile || profile.role !== 'admin') return [];

        const { data } = await supabaseClient
            .from('verification_docs')
            .select('*, users!inner(id, fullName, email, club)')
            .eq('review_status', 'pending')
            .eq('users.club', profile.club || '');
        return data || [];
    }

    async function reviewVerificationDoc(docId, reviewStatus, reviewNote) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Not authenticated.' };

        try {
            const { data, error } = await supabaseClient.rpc('vogyr_review_verification_doc', {
                p_doc_id: docId,
                p_review_status: reviewStatus,
                p_review_note: reviewNote || ''
            });
            if (error) return { success: false, message: error.message };
            if (!data || !data.ok) return { success: false, message: (data && data.error) || 'Could not review document.' };
            return { success: true, trustScore: data };
        } catch (err) {
            return { success: false, message: err.message || 'Could not review document.' };
        }
    }

    async function getAllTrustScores() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];

        const { data: profile } = await supabaseClient
            .from('users')
            .select('role, club')
            .eq('id', user.id)
            .single();
        if (!profile || profile.role !== 'admin') return [];

        const { data } = await supabaseClient
            .from('user_trust_scores')
            .select('*, users!inner(id, fullName, email, club, role)')
            .eq('users.club', profile.club || '')
            .order('trust_score', { ascending: true });
        return data || [];
    }

    function isUserVisible(trustLevel) {
        return !trustLevel || trustLevel === 'trusted' || trustLevel === 'unverified';
    }

    // ── Route optimization & Google Maps ──────────────────────

    function haversineKm(lat1, lon1, lat2, lon2) {
        const R = 6371;
        const toRad = (d) => (d * Math.PI) / 180;
        const dLat = toRad(lat2 - lat1);
        const dLon = toRad(lon2 - lon1);
        const a = Math.sin(dLat / 2) ** 2 +
            Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
        return 2 * R * Math.asin(Math.sqrt(a));
    }

    async function geocodeLocation(name) {
        if (!name) return null;
        const cache = geocodeLocation._cache || (geocodeLocation._cache = new Map());
        const key = name.trim().toLowerCase();
        if (cache.has(key)) return cache.get(key);

        try {
            const res = await fetch(
                `https://geocoding-api.open-meteo.com/v1/search?name=${encodeURIComponent(name)}&count=1&language=en&format=json`
            );
            const json = await res.json();
            const first = json && json.results && json.results[0];
            const result = first ? { lat: first.latitude, lon: first.longitude } : null;
            cache.set(key, result);
            return result;
        } catch (err) {
            return null;
        }
    }

    async function optimizePickupOrder(startLocation, destination, pickups) {
        const startGeo = await geocodeLocation(startLocation);
        const current = startGeo ? { name: startLocation, ...startGeo } : { name: startLocation, lat: null, lon: null };

        const withCoords = [];
        for (const p of pickups) {
            const geo = await geocodeLocation(p);
            withCoords.push({ name: p, ...(geo || { lat: null, lon: null }) });
        }

        const ordered = [];
        const unvisited = withCoords.filter(p => p.lat !== null && p.lon !== null);
        const ungeocoded = withCoords.filter(p => p.lat === null || p.lon === null);
        void destination;

        while (unvisited.length > 0) {
            let bestIdx = 0;
            let bestDist = Infinity;
            for (let i = 0; i < unvisited.length; i++) {
                if (current.lat == null || current.lon == null) { bestIdx = 0; break; }
                const d = haversineKm(current.lat, current.lon, unvisited[i].lat, unvisited[i].lon);
                if (d < bestDist) { bestDist = d; bestIdx = i; }
            }
            ordered.push(unvisited[bestIdx].name);
            current = unvisited[bestIdx];
            unvisited.splice(bestIdx, 1);
        }

        // Un-geocoded pickups append at the end in original order
        ungeocoded.forEach(p => ordered.push(p.name));
        return { ordered, total: ordered.length };
    }

    function buildDirectionsUrl(startLocation, destination, orderedPickups) {
        const base = 'https://www.google.com/maps/dir/?api=1';
        const origin = `origin=${encodeURIComponent(startLocation || '')}`;
        const dest = `destination=${encodeURIComponent(destination || '')}`;
        const wp = orderedPickups && orderedPickups.length
            ? `&waypoints=${encodeURIComponent(orderedPickups.slice(0, 10).join('|'))}`
            : '';
        return `${base}&${origin}&${dest}${wp}&travelmode=driving`;
    }

    function buildMapSearchUrl(place) {
        return `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(place || '')}`;
    }

    function getEmbedMapSrc(address) {
        const key = (window.__VOGYR_CONFIG__ || {}).GOOGLE_MAPS_API_KEY;
        if (!key) return null;
        return `https://www.google.com/maps/embed/v1/place?key=${encodeURIComponent(key)}&q=${encodeURIComponent(address || '')}`;
    }

    // ── Weather alerts (Open-Meteo, no API key) ───────────────

    function decodeWeatherCode(code) {
        const map = {
            0: 'Clear sky', 1: 'Mostly clear', 2: 'Partly cloudy', 3: 'Overcast',
            45: 'Fog', 48: 'Rime fog',
            51: 'Light drizzle', 53: 'Drizzle', 55: 'Heavy drizzle',
            56: 'Freezing drizzle', 57: 'Freezing drizzle',
            61: 'Light rain', 63: 'Rain', 65: 'Heavy rain',
            66: 'Freezing rain', 67: 'Freezing rain',
            71: 'Light snow', 73: 'Snow', 75: 'Heavy snow', 77: 'Snow grains',
            80: 'Light showers', 81: 'Rain showers', 82: 'Heavy showers',
            85: 'Snow showers', 86: 'Snow showers',
            95: 'Thunderstorm', 96: 'Thunderstorm with hail', 99: 'Severe thunderstorm'
        };
        return map[code] || 'Changing conditions';
    }

    function weatherAdvisoryLevel(code, precipProb) {
        const severe = [82, 75, 86, 95, 96, 99, 65, 67, 57];
        if (severe.includes(code)) return 'severe';
        const advisory = [71, 73, 80, 81, 45, 48, 85, 51, 53, 61, 63, 66];
        if (advisory.includes(code)) return 'advisory';
        if (code >= 61 && precipProb >= 60) return 'advisory';
        return 'ok';
    }

    async function getWeatherAlert(location, dateStr) {
        const geo = await geocodeLocation(location);
        if (!geo) return null;

        const forecastDate = dateStr || new Date().toISOString().slice(0, 10);
        try {
            const url = `https://api.open-meteo.com/v1/forecast?latitude=${geo.lat}&longitude=${geo.lon}` +
                `&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,wind_speed_10m_max` +
                `&temperature_unit=fahrenheit&wind_speed_unit=mph&timezone=auto&forecast_days=3`;
            const res = await fetch(url);
            const json = await res.json();
            if (!json.daily) return null;

            const idx = (json.daily.time || []).indexOf(forecastDate);
            if (idx === -1) return null;

            const code = json.daily.weather_code[idx];
            const precipProb = json.daily.precipitation_probability_max[idx];
            const level = weatherAdvisoryLevel(code, precipProb);

            if (level === 'ok') return null;

            const hi = json.daily.temperature_2m_max[idx];
            const lo = json.daily.temperature_2m_min[idx];
            const wind = json.daily.wind_speed_10m_max[idx];
            const condition = decodeWeatherCode(code);

            const parts = [`${condition} expected on ${forecastDate}`];
            if (hi != null && lo != null) parts.push(`${lo}–${hi}°F`);
            if (precipProb != null) parts.push(`${precipProb}% chance of precipitation`);
            if (wind != null && wind >= 25) parts.push(`gusts up to ${wind} mph`);

            return {
                level,
                code,
                condition,
                message: parts.join(' · '),
                date: forecastDate
            };
        } catch (err) {
            return null;
        }
    }

    // ── Calendar export (.ics) ────────────────────────────────

    function downloadICS({ title, startDate, startTime, endTime, location, description }) {
        const pad = (n) => String(n).padStart(2, '0');
        const toIcsLocal = (dateStr, timeStr) => {
            if (!dateStr) return null;
            const [y, m, d] = dateStr.split('-');
            const [hh, mm] = (timeStr || '00:00').split(':');
            return `${y}${m}${d}T${pad(hh)}${pad(mm)}00`;
        };

        const start = toIcsLocal(startDate, startTime);
        if (!start) return;
        let end = toIcsLocal(startDate, endTime);
        if (!end) end = toIcsLocal(startDate, '23:59');

        const uid = `vogyr-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@vogyr.app`;
        const esc = (s) => (s || '').replace(/,/g, '\\,').replace(/;/g, '\\;').replace(/\n/g, '\\n');
        const lines = [
            'BEGIN:VCALENDAR',
            'VERSION:2.0',
            'PRODID:-//Vogyr//Carpool//EN',
            'BEGIN:VEVENT',
            `UID:${uid}`,
            `DTSTAMP:${new Date().toISOString().replace(/[-:]/g, '').slice(0, 15)}00Z`,
            `DTSTART:${start}`,
            `DTEND:${end}`,
            `SUMMARY:${esc(title)}`,
            `LOCATION:${esc(location)}`,
            `DESCRIPTION:${esc(description)}`,
            'END:VEVENT',
            'END:VCALENDAR'
        ].join('\r\n');

        const blob = new Blob([lines], { type: 'text/calendar;charset=utf-8' });
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = `vogyr-carpool-${start}.ics`;
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
        URL.revokeObjectURL(url);
    }

    // ============================================================
    // COACH DASHBOARD & ACADEMY MANAGEMENT
    // ============================================================

    function isStaffRole(role) {
        return role === 'coach' || role === 'admin';
    }

    function _todayStr() {
        const d = new Date();
        const m = String(d.getMonth() + 1).padStart(2, '0');
        const day = String(d.getDate()).padStart(2, '0');
        return `${d.getFullYear()}-${m}-${day}`;
    }

    async function _notifyCoaches(club, type, message, referenceId) {
        if (!club) return;
        try {
            const { data } = await supabaseClient
                .from('users')
                .select('id')
                .eq('club', club)
                .in('role', ['coach', 'admin']);
            (data || []).forEach(u => addNotification(u.id, type, message, referenceId || null));
        } catch (err) {
            console.warn('notifyCoaches failed:', err);
        }
    }

    async function _findPlayerForUser(user) {
        if (!user) return null;
        const club = user.club || '';
        const { data } = await supabaseClient
            .from('players')
            .select('*')
            .eq('club', club)
            .eq('is_active', true);
        const list = data || [];
        return list.find(p => p.user_id && p.user_id === user.id) ||
            list.find(p => p.name && user.fullName && p.name.toLowerCase() === user.fullName.toLowerCase()) || null;
    }

    async function _findPracticeForUser(user, dateStr) {
        if (!user) return null;
        const club = user.club || '';
        let query = supabaseClient
            .from('practices')
            .select('*')
            .eq('club', club)
            .eq('date', dateStr);
        if (user.team) query = query.eq('team', user.team);
        const { data } = await query.limit(1);
        return (data && data[0]) || null;
    }

    async function _syncAttendanceFromRequest(requestId, status) {
        try {
            const { data: req } = await supabaseClient
                .from('requests')
                .select('rider_id, rides(date, club)')
                .eq('id', requestId)
                .single();
            if (!req || !req.rides) return { changed: false, practiceTitle: null, playerName: '' };
            const { data: rider } = await supabaseClient
                .from('users')
                .select('id, fullName, club, team')
                .eq('id', req.rider_id)
                .single();
            if (!rider) return { changed: false, practiceTitle: null, playerName: '' };
            const player = await _findPlayerForUser(rider);
            if (!player) return { changed: false, practiceTitle: null, playerName: '' };
            const practice = await _findPracticeForUser(rider, req.rides.date);
            if (!practice) return { changed: false, practiceTitle: null, playerName: '' };

            const { data: existing } = await supabaseClient
                .from('attendance')
                .select('id, status, source')
                .eq('practice_id', practice.id)
                .eq('player_id', player.id)
                .maybeSingle();

            let changed = false;
            if (!existing) {
                await supabaseClient.from('attendance').insert({
                    practice_id: practice.id,
                    player_id: player.id,
                    status: status,
                    source: 'ride',
                    updated_at: new Date().toISOString()
                });
                changed = true;
            } else if (existing.status !== status) {
                const canOverride = existing.source !== 'manual' || status === 'attending';
                if (canOverride) {
                    await supabaseClient.from('attendance').update({
                        status: status,
                        source: 'ride',
                        updated_at: new Date().toISOString()
                    }).eq('id', existing.id);
                    changed = true;
                }
            }
            return { changed, practiceTitle: practice.title, playerName: player.name };
        } catch (err) {
            console.warn('syncAttendance failed:', err);
            return { changed: false, practiceTitle: null, playerName: '' };
        }
    }

    async function _upsertAttendance(practiceId, playerId, status, source, club, playerName) {
        const { data: existing } = await supabaseClient
            .from('attendance')
            .select('id, status')
            .eq('practice_id', practiceId)
            .eq('player_id', playerId)
            .maybeSingle();

        const now = new Date().toISOString();
        let changed = false;
        if (!existing) {
            const { error } = await supabaseClient.from('attendance').insert({
                practice_id: practiceId, player_id: playerId, status, source, updated_at: now
            });
            if (error) return { success: false, message: error.message };
            changed = true;
        } else if (existing.status !== status) {
            const { error } = await supabaseClient.from('attendance').update({ status, source, updated_at: now }).eq('id', existing.id);
            if (error) return { success: false, message: error.message };
            changed = true;
        }

        if (changed) {
            if (status === 'not_attending') {
                _notifyCoaches(club, 'attendance', `${playerName || 'A player'} will not attend practice.`, playerId);
            } else if (status === 'attending') {
                _notifyCoaches(club, 'attendance', `${playerName || 'A player'} confirmed attendance.`, playerId);
            }
            _maybeSendAttendanceAlert(practiceId, club);
        }
        return { success: true };
    }

    async function _maybeSendAttendanceAlert(practiceId, club) {
        try {
            const settings = await getAcademySettings(club);
            const threshold = settings && settings.attendance_alert_threshold != null ? settings.attendance_alert_threshold : 60;
            const summary = await getAttendanceSummary(practiceId);
            if (!summary.expected) return;
            const pct = Math.round(summary.attending / summary.expected * 100);
            if (pct >= threshold) return;

            const { data: practice } = await supabaseClient
                .from('practices')
                .select('id, title, date, alert_sent_at')
                .eq('id', practiceId)
                .single();
            if (!practice) return;
            const lastSent = practice.alert_sent_at ? practice.alert_sent_at.slice(0, 10) : '';
            if (lastSent === _todayStr()) return;

            await supabaseClient.from('practices').update({ alert_sent_at: new Date().toISOString() }).eq('id', practiceId);
            _notifyCoaches(club, 'attendance_alert', `⚠️ Attendance for ${practice.title || 'practice'} on ${practice.date} is at ${pct}% — below the ${threshold}% threshold.`, practiceId);
        } catch (err) {
            console.warn('sendAttendanceAlert failed:', err);
        }
    }

    async function getPlayers(filters) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return [];
        const club = (filters && filters.club !== undefined) ? filters.club : (me.club || '');
        let query = supabaseClient.from('players').select('*').eq('club', club);
        if (filters && filters.team && filters.team !== 'All') query = query.eq('team', filters.team);
        if (filters && filters.activeOnly) query = query.eq('is_active', true);
        const { data } = await query.order('name', { ascending: true });
        return data || [];
    }

    async function addPlayer(p) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };
        const club = me.club || '';
        let user_id = null;
        if (p.userEmail) {
            const { data } = await supabaseClient.from('users').select('id').eq('email', p.userEmail).maybeSingle();
            if (data) user_id = data.id;
        }
        const { data, error } = await supabaseClient.from('players').insert({
            club,
            team: p.team || me.team || '',
            name: p.name,
            parent_name: p.parentName || '',
            emergency_contact: p.emergencyContact || '',
            user_id,
            is_active: true
        }).select().single();
        if (error) return { success: false, message: error.message };
        return { success: true, player: data };
    }

    async function updatePlayer(playerId, patch) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };
        const { error } = await supabaseClient.from('players').update(patch).eq('id', playerId);
        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function removePlayer(playerId) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };
        const { error } = await supabaseClient.from('players').delete().eq('id', playerId);
        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function getPractices(filters) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return [];
        const club = (filters && filters.club) || me.club || '';
        let query = supabaseClient.from('practices').select('*').eq('club', club);
        if (filters) {
            if (filters.team && filters.team !== 'All') query = query.eq('team', filters.team);
            if (filters.date) query = query.eq('date', filters.date);
            if (filters.upcoming) query = query.gte('date', _todayStr());
        }
        const { data } = await query.order('date', { ascending: true });
        return data || [];
    }

    async function addPractice(p) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };
        const { data, error } = await supabaseClient.from('practices').insert({
            club: me.club || '',
            team: p.team || me.team || '',
            title: p.title || 'Practice',
            date: p.date,
            time: p.time || '',
            location: p.location || '',
            created_by: me.id
        }).select().single();
        if (error) return { success: false, message: error.message };
        return { success: true, practice: data };
    }

    async function updatePractice(practiceId, patch) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };
        const { error } = await supabaseClient.from('practices').update(patch).eq('id', practiceId);
        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function deletePractice(practiceId) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };
        const { error } = await supabaseClient.from('practices').delete().eq('id', practiceId);
        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function getAttendance(practiceId) {
        if (!practiceId) return [];
        const { data } = await supabaseClient
            .from('attendance')
            .select('*, players(name, team, parent_name, emergency_contact, user_id, club)')
            .eq('practice_id', practiceId);
        return data || [];
    }

    async function getAttendanceSummary(practiceId) {
        const att = await getAttendance(practiceId);
        const attending = att.filter(a => a.status === 'attending').length;
        const absent = att.filter(a => a.status === 'not_attending').length;
        const pending = att.filter(a => a.status === 'pending').length;
        const expected = attending + absent + pending;
        return {
            attending, absent, pending, expected,
            percent: expected ? Math.round(attending / expected * 100) : 0
        };
    }

    async function setAttendance(practiceId, playerId, status) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };
        const { data: player } = await supabaseClient.from('players').select('name, club').eq('id', playerId).single();
        if (!player) return { success: false, message: 'Player not found.' };
        return _upsertAttendance(practiceId, playerId, status, 'manual', player.club || me.club || '', player.name || 'Player');
    }

    async function setMyAttendance(dateStr, status) {
        const me = await getCurrentUser();
        if (!me) return { success: false, message: 'Please log in.' };
        const player = await _findPlayerForUser(me);
        if (!player) return { success: false, message: 'No player profile linked to your account. Ask your coach to add you to the roster.' };
        const practice = await _findPracticeForUser(me, dateStr);
        if (!practice) return { success: false, message: 'No practice scheduled for that date.' };
        const res = await _upsertAttendance(practice.id, player.id, status, 'manual', me.club || '', player.name || '');
        return { ...res, practice: { id: practice.id, title: practice.title, date: practice.date, time: practice.time, location: practice.location } };
    }

    async function getMyPracticeStatus(dateStr) {
        const me = await getCurrentUser();
        if (!me) return null;
        const player = await _findPlayerForUser(me);
        if (!player) return { practice: null, status: null };
        const practice = await _findPracticeForUser(me, dateStr || _todayStr());
        if (!practice) return { practice: null, status: null };
        const { data } = await supabaseClient
            .from('attendance')
            .select('status, updated_at')
            .eq('practice_id', practice.id)
            .eq('player_id', player.id)
            .maybeSingle();
        return {
            practice: { id: practice.id, title: practice.title, date: practice.date, time: practice.time, location: practice.location, team: practice.team },
            status: data ? data.status : 'pending'
        };
    }

    async function getCoachDashboardStats(dateStr) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return null;
        const club = me.club || '';
        const date = dateStr || _todayStr();

        const [players, practices, ridesRes] = await Promise.all([
            getPlayers({ activeOnly: true }),
            getPractices({ date }),
            supabaseClient.from('rides').select(RIDE_SAFE_COLUMNS).eq('date', date)
        ]);

        const clubRides = (ridesRes.data || []).filter(r => (r.club || '') === club);
        const rideIds = clubRides.map(r => r.id);
        let requests = [];
        if (rideIds.length) {
            const { data } = await supabaseClient.from('requests').select(`${REQUEST_SAFE_COLUMNS}, rides(${RIDE_SAFE_COLUMNS})`).in('ride_id', rideIds);
            requests = data || [];
        }

        const practice = (practices && practices[0]) || null;
        let attendance = [];
        if (practice) attendance = await getAttendance(practice.id);
        const attByPlayer = {};
        attendance.forEach(a => { attByPlayer[a.player_id] = a.status; });

        const acceptedRiderIds = new Set(requests.filter(r => r.status === 'accepted').map(r => r.rider_id));
        const requestedRiderIds = new Set(requests.map(r => r.rider_id));
        const volunteerDrivers = new Set(clubRides.map(r => r.driver_id));
        const attending = attendance.filter(a => a.status === 'attending').length;
        const absent = attendance.filter(a => a.status === 'not_attending').length;

        const withoutTransport = players.filter(p =>
            attByPlayer[p.id] !== 'not_attending' && !acceptedRiderIds.has(p.user_id)
        ).length;

        return {
            date,
            practice,
            club,
            totalPlayers: players.length,
            confirmed: attending,
            absent,
            pending: attendance.filter(a => a.status === 'pending').length,
            requestedRides: requestedRiderIds.size,
            withoutTransport,
            volunteerDrivers: volunteerDrivers.size,
            pendingRequests: requests.filter(r => r.status === 'pending').length,
            attendancePercent: players.length ? Math.round(attending / players.length * 100) : 0
        };
    }

    async function getRosterView(dateStr) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { rows: [], date: dateStr };
        const date = dateStr || _todayStr();

        const players = await getPlayers({ activeOnly: true });
        const practices = await getPractices({ date });
        const practice = (practices && practices[0]) || null;
        let attendance = [];
        if (practice) attendance = await getAttendance(practice.id);
        const attByPlayer = {};
        attendance.forEach(a => { attByPlayer[a.player_id] = a.status; });

        const ridesRes = await supabaseClient.from('rides').select(RIDE_SAFE_COLUMNS).eq('date', date);
        const clubRides = (ridesRes.data || []).filter(r => (r.club || '') === (me.club || ''));
        const rideIds = clubRides.map(r => r.id);
        let requests = [];
        if (rideIds.length) {
            const { data } = await supabaseClient.from('requests').select(REQUEST_SAFE_COLUMNS).in('ride_id', rideIds);
            requests = data || [];
        }

        const reqByRider = {};
        requests.forEach(r => {
            if (!reqByRider[r.rider_id]) reqByRider[r.rider_id] = [];
            reqByRider[r.rider_id].push(r);
        });
        const rideById = {};
        clubRides.forEach(r => { rideById[r.id] = r; });

        const rows = players.map(p => {
            const reqs = reqByRider[p.user_id] || [];
            const activeReq = reqs.find(r => r.status === 'accepted') ||
                reqs.find(r => r.status === 'pending') || null;
            const ride = activeReq ? rideById[activeReq.ride_id] : null;
            return {
                id: p.id,
                name: p.name,
                team: p.team || '',
                attendance: attByPlayer[p.id] || 'pending',
                rideStatus: activeReq ? activeReq.status : 'none',
                assignedDriver: ride ? (ride.driver_name || '') : '',
                rideDestination: ride ? (ride.destination || '') : '',
                emergencyContact: p.emergency_contact || '',
                parentName: p.parent_name || '',
                userId: p.user_id || null
            };
        });

        return { rows, date, practice };
    }

    async function getClubRequests() {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return [];
        const club = me.club || '';
        const { data: rides } = await supabaseClient.from('rides').select(RIDE_SAFE_COLUMNS);
        const clubRides = (rides || []).filter(r => (r.club || '') === club);
        const rideIds = clubRides.map(r => r.id);
        if (!rideIds.length) return [];
        const { data } = await supabaseClient
            .from('requests')
            .select(`${REQUEST_SAFE_COLUMNS}, rides(${RIDE_SAFE_COLUMNS})`)
            .in('ride_id', rideIds)
            .order('created_at', { ascending: false });
        return (data || []).map(req => ({ ...req, rideDetails: _normalizeRideDetails(req.rides) }));
    }

    async function getAvailableRidesForReassign() {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return [];
        const club = me.club || '';
        const { data } = await supabaseClient
            .from('rides')
            .select(RIDE_SAFE_COLUMNS)
            .gt('seats_available', 0)
            .neq('status', 'cancelled');
        return (data || []).filter(r => (r.club || '') === club && (r.date || '') >= _todayStr());
    }

    async function reassignRequest(requestId, newRideId) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };

        const { data: req } = await supabaseClient.from('requests').select(REQUEST_SAFE_COLUMNS).eq('id', requestId).single();
        if (!req) return { success: false, message: 'Request not found.' };
        const { data: newRide } = await supabaseClient.from('rides').select(RIDE_SAFE_COLUMNS).eq('id', newRideId).single();
        if (!newRide) return { success: false, message: 'Destination ride not found.' };
        if (newRide.seats_available <= 0) return { success: false, message: 'Destination ride is full.' };
        if (newRide.id === req.ride_id) return { success: false, message: 'Rider is already on that ride.' };

        let oldRide = null;
        if (req.status === 'accepted') {
            const res = await supabaseClient.from('rides').select('seats_available').eq('id', req.ride_id).single();
            oldRide = res.data;
            if (oldRide) {
                await supabaseClient.from('rides').update({ seats_available: oldRide.seats_available + 1 }).eq('id', req.ride_id);
            }
        }

        const { data: decremented } = await supabaseClient
            .from('rides')
            .update({ seats_available: newRide.seats_available - 1 })
            .eq('id', newRideId)
            .eq('seats_available', newRide.seats_available)
            .select('id')
            .single();
        if (!decremented) {
            if (oldRide) await supabaseClient.from('rides').update({ seats_available: oldRide.seats_available }).eq('id', req.ride_id);
            return { success: false, message: 'A seat was just taken on the destination ride.' };
        }

        const { error } = await supabaseClient
            .from('requests')
            .update({ ride_id: newRideId, driver_id: newRide.driver_id })
            .eq('id', requestId);
        if (error) {
            await supabaseClient.from('rides').update({ seats_available: newRide.seats_available }).eq('id', newRideId);
            if (oldRide) await supabaseClient.from('rides').update({ seats_available: oldRide.seats_available }).eq('id', req.ride_id);
            return { success: false, message: error.message };
        }

        addNotification(req.rider_id, 'reassigned', `Your ride to ${newRide.destination} on ${newRide.date} was reassigned to driver ${newRide.driver_name}.`, requestId);
        addNotification(newRide.driver_id, 'reassigned', `${req.rider_name} was assigned to your ride to ${newRide.destination} on ${newRide.date}.`, requestId);
        _notifyCoaches(me.club || '', 'ride_updated', `${req.rider_name} reassigned to ${newRide.driver_name} for ${newRide.destination} on ${newRide.date}.`, requestId);

        return { success: true };
    }

    async function cancelRide(rideId, reason) {
        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_cancel_ride', { p_ride_id: rideId });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            const { data: ride } = await supabaseClient.from('rides').select('club, destination, date').eq('id', rideId).single();
            if (ride) {
                _notifyCoaches(ride.club || '', 'ride_cancelled', `Ride to ${ride.destination} on ${ride.date} was cancelled${reason ? ' - ' + reason : ''}.`, rideId);
            }
            return { success: true };
        } catch (err) {
            return { success: false, message: err.message || 'Could not cancel ride.' };
        }
    }

    async function getRideHistory() {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return [];
        const club = me.club || '';
        const { data } = await supabaseClient.from('rides').select(RIDE_SAFE_COLUMNS).in('status', ['completed', 'cancelled']);
        return (data || [])
            .filter(r => (r.club || '') === club)
            .sort((a, b) => (b.date || '').localeCompare(a.date || ''));
    }

    async function getAnalytics() {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return null;
        const club = me.club || '';

        const players = await getPlayers({ activeOnly: true });
        const practices = await getPractices({});
        const ridesRes = await supabaseClient.from('rides').select(RIDE_SAFE_COLUMNS);
        const reqRes = await supabaseClient.from('requests').select(`${REQUEST_SAFE_COLUMNS}, rides(${RIDE_SAFE_COLUMNS})`);
        const tripsRes = await supabaseClient.from('trips').select('ride_id').eq('status', 'completed');

        const clubRides = (ridesRes.data || []).filter(r => (r.club || '') === club);
        const rideIds = new Set(clubRides.map(r => r.id));
        const clubRequests = (reqRes.data || []).filter(r => rideIds.has(r.ride_id));

        const weekKey = (d) => {
            const dt = new Date(d + 'T00:00:00');
            const oneJan = new Date(dt.getFullYear(), 0, 1);
            const day = Math.ceil(((dt - oneJan) / 86400000 + oneJan.getDay() + 1) / 7);
            return `${dt.getFullYear()}-W${day}`;
        };
        const monthKey = (d) => d.slice(0, 7);

        const attRaw = practices.length
            ? await supabaseClient.from('attendance').select('status, practices(date)').in('practice_id', practices.map(p => p.id))
            : { data: [] };
        const attRows = attRaw.data || [];
        const attByWeek = {};
        const attByMonth = {};
        attRows.forEach(a => {
            const date = a.practices && a.practices.date;
            if (!date || a.status !== 'attending') return;
            const wk = weekKey(date);
            attByWeek[wk] = (attByWeek[wk] || 0) + 1;
            const mo = monthKey(date);
            attByMonth[mo] = (attByMonth[mo] || 0) + 1;
        });

        const last8Weeks = [];
        for (let i = 7; i >= 0; i--) {
            const d = new Date();
            d.setDate(d.getDate() - i * 7);
            const iso = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
            last8Weeks.push({ label: weekKey(iso), count: attByWeek[weekKey(iso)] || 0 });
        }
        const last6Months = [];
        for (let i = 5; i >= 0; i--) {
            const d = new Date();
            d.setMonth(d.getMonth() - i);
            const mo = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
            last6Months.push({ label: mo, count: attByMonth[mo] || 0 });
        }

        const accepted = clubRequests.filter(r => r.status === 'accepted').length;
        const completedReq = clubRequests.filter(r => r.status === 'completed').length;
        const completedRideIds = new Set((tripsRes.data || []).map(t => t.ride_id));
        const completedViaTrips = clubRides.filter(r => completedRideIds.has(r.id)).length;
        const completedTotal = completedReq + completedViaTrips;
        const coordinatedTotal = accepted + completedReq;
        const completionRate = coordinatedTotal ? Math.round(completedTotal / coordinatedTotal * 100) : 0;

        const ridesByDate = {};
        clubRides.forEach(r => {
            if (r.status !== 'cancelled') {
                if (!ridesByDate[r.date]) ridesByDate[r.date] = new Set();
                ridesByDate[r.date].add(r.driver_id);
            }
        });
        const dates = Object.keys(ridesByDate);
        const avgVolunteers = dates.length ? dates.reduce((s, d) => s + ridesByDate[d].size, 0) / dates.length : 0;

        const driverCounts = {};
        clubRequests.forEach(r => {
            if (r.status === 'accepted' || r.status === 'completed') {
                const n = (r.rides && r.rides.driver_name) || 'Driver';
                driverCounts[n] = (driverCounts[n] || 0) + 1;
            }
        });
        const mostActiveDrivers = Object.entries(driverCounts)
            .map(([name, count]) => ({ name, count }))
            .sort((a, b) => b.count - a.count)
            .slice(0, 5);

        return {
            totalPlayers: players.length,
            ridesCoordinated: clubRides.length,
            totalRequests: clubRequests.length,
            attendanceByWeek: last8Weeks,
            attendanceByMonth: last6Months,
            completionRate,
            avgVolunteers: Math.round(avgVolunteers * 10) / 10,
            mostActiveDrivers
        };
    }

    async function getAcademyStats() {
        const me = await getCurrentUser();
        if (!me || me.role !== 'admin') return null;
        const club = me.club || '';

        const [players, usersRes, ridesRes, reqRes, practices] = await Promise.all([
            getPlayers({ activeOnly: true }),
            supabaseClient.from('users').select(USER_SAFE_COLUMNS),
            supabaseClient.from('rides').select(RIDE_SAFE_COLUMNS),
            supabaseClient.from('requests').select(REQUEST_SAFE_COLUMNS),
            getPractices({})
        ]);

        const clubUsers = (usersRes.data || []).filter(u => (u.club || '') === club);
        const clubRides = (ridesRes.data || []).filter(r => (r.club || '') === club);
        const rideIds = new Set(clubRides.map(r => r.id));
        const clubRequests = (reqRes.data || []).filter(r => rideIds.has(r.ride_id));

        const activeFamilies = new Set(clubRequests.map(r => r.rider_id));
        clubUsers.forEach(u => { if (u.role === 'parent') activeFamilies.add(u.id); });

        const cutoff = new Date(Date.now() - 30 * 86400000).toISOString().slice(0, 10);
        const activeDrivers = new Set(clubRides.filter(r => (r.date || '') >= cutoff).map(r => r.driver_id));

        const now = _todayStr();
        const month = now.slice(0, 7);
        const upcomingPractices = (practices || []).filter(p => (p.date || '') >= now);
        const ridesThisMonth = clubRides.filter(r => (r.date || '').startsWith(month)).length;

        const practicesById = {};
        (practices || []).forEach(p => { practicesById[p.id] = p; });
        const attRaw = practices.length
            ? await supabaseClient.from('attendance').select('status, practice_id').in('practice_id', practices.map(p => p.id))
            : { data: [] };
        const attRows = attRaw.data || [];
        const byDay = {};
        attRows.forEach(a => {
            const p = practicesById[a.practice_id];
            if (!p || !p.date || a.status !== 'attending') return;
            byDay[p.date] = (byDay[p.date] || 0) + 1;
        });
        const trend = [];
        for (let i = 13; i >= 0; i--) {
            const d = new Date();
            d.setDate(d.getDate() - i);
            const iso = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
            trend.push({ date: iso.slice(5), count: byDay[iso] || 0 });
        }

        return {
            totalPlayers: players.length,
            totalCoaches: clubUsers.filter(u => u.role === 'coach').length,
            totalAdmins: clubUsers.filter(u => u.role === 'admin').length,
            activeFamilies: activeFamilies.size,
            activeDrivers: activeDrivers.size,
            upcomingPractices: upcomingPractices.length,
            ridesThisMonth,
            attendanceTrend: trend
        };
    }

    async function getCoaches() {
        const me = await getCurrentUser();
        if (!me || me.role !== 'admin') return [];
        const club = me.club || '';
        const { data } = await supabaseClient
            .from('users')
            .select('id, fullName, email, role, avatar, team')
            .eq('club', club)
            .in('role', ['coach', 'admin']);
        return data || [];
    }

    async function setUserRole(userId, role) {
        const me = await getCurrentUser();
        if (!me || me.role !== 'admin') return { success: false, message: 'Admins only.' };
        if (!['parent', 'rider', 'driver', 'coach', 'admin'].includes(role)) {
            return { success: false, message: 'Invalid role.' };
        }
        try {
            const { data: rpcData, error: rpcErr } = await supabaseClient.rpc('vogyr_set_user_role', { target_id: userId, new_role: role });
            if (rpcErr) return { success: false, message: rpcErr.message };
            if (!rpcData || !rpcData.ok) return { success: false, message: (rpcData && rpcData.error) || 'Not allowed.' };
            return { success: true };
        } catch (err) {
            return { success: false, message: err.message || 'Could not update role.' };
        }
    }

    async function getAcademySettings(club) {
        const me = await getCurrentUser();
        const c = club || (me && me.club) || '';
        if (!me || !c) return null;
        const { data } = await supabaseClient
            .from('academy_settings')
            .select('*')
            .eq('club', c)
            .maybeSingle();
        return data || null;
    }

    async function updateAcademySettings(patch) {
        const me = await getCurrentUser();
        if (!me || !isStaffRole(me.role)) return { success: false, message: 'Coaches only.' };
        const club = me.club || '';
        const { data: existing } = await supabaseClient
            .from('academy_settings')
            .select('club')
            .eq('club', club)
            .maybeSingle();
        const row = {
            club,
            attendance_alert_threshold: patch.attendanceAlertThreshold,
            updated_at: new Date().toISOString()
        };
        const { error } = existing
            ? await supabaseClient.from('academy_settings').update(row).eq('club', club)
            : await supabaseClient.from('academy_settings').insert(row);
        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    // ── Admin bootstrap (invite-code claim) ───────────────────

    async function claimAdmin(inviteCode) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Please log in first.' };
        const code = (inviteCode || '').trim();
        if (!code) return { success: false, message: 'Invite code is required.' };

        const { data, error } = await supabaseClient.rpc('vogyr_claim_admin', { invite_code: code });
        if (error) return { success: false, message: error.message };
        if (data === true) {
            return { success: true };
        }
        // Do not disclose the expected code.
        return { success: false, message: 'Invalid invite code.' };
    }

    function subscribeToPractices(onChange) {
        return supabaseClient
            .channel('academy-practices')
            .on('postgres_changes', { event: '*', schema: 'public', table: 'practices' }, onChange)
            .subscribe();
    }

    function unsubscribeFromPractices(channel) {
        if (channel) supabaseClient.removeChannel(channel);
    }

    function subscribeToAttendance(onChange) {
        return supabaseClient
            .channel('academy-attendance')
            .on('postgres_changes', { event: '*', schema: 'public', table: 'attendance' }, onChange)
            .subscribe();
    }

    function unsubscribeFromAttendance(channel) {
        if (channel) supabaseClient.removeChannel(channel);
    }

    return {
        DEFAULT_AVATAR,
        getCurrentUser,
        signInWithGoogle,
        handleGoogleCallback,
        register,
        login,
        logout,
        updateProfile,
        offerRide,
        canOfferRide,
        linkGuardian,
        unlinkGuardian,
        findRides,
        findSquadRides,
        getAllRides,
        getAllRequests,
        requestRide,
        approveRideRequest,
        acceptRequest,
        declineRequest,
        getMyOffers,
        getMyRequests,
        getIncomingRequests,
        getNotifications,
        markNotificationsRead,
        addNotification,
        getRequestContact,
        findSmartMatches,
        getMessages,
        sendMessage,
        subscribeToMessages,
        unsubscribeFromMessages,
        subscribeToRequests,
        unsubscribeFromRequests,
        subscribeToNotifications,
        unsubscribeFromNotifications,
        subscribeToRides,
        unsubscribeFromRides,
        getMyVerification,
        submitVerification,
        getVerificationSummary,
        getVerifiedDriverIds,
        maskSensitive,
        getTripByRide,
        getOrCreateTrip,
        startTrip,
        markTripArrived,
        completeTrip,
        cancelTrip,
        getActiveTrips,
        logTripEvent,
        getTripEvents,
        subscribeToTrips,
        unsubscribeFromTrips,
        subscribeToTripEvents,
        unsubscribeFromTripEvents,
        getTrustedContacts,
        addTrustedContact,
        removeTrustedContact,
        submitReport,
        getMyReports,
        optimizePickupOrder,
        buildDirectionsUrl,
        buildMapSearchUrl,
        getEmbedMapSrc,
        geocodeLocation,
        getWeatherAlert,
        decodeWeatherCode,
        downloadICS,
        isStaffRole,
        getPlayers,
        addPlayer,
        updatePlayer,
        removePlayer,
        getPractices,
        addPractice,
        updatePractice,
        deletePractice,
        getAttendance,
        getAttendanceSummary,
        setAttendance,
        setMyAttendance,
        getMyPracticeStatus,
        getCoachDashboardStats,
        getRosterView,
        getClubRequests,
        getAvailableRidesForReassign,
        reassignRequest,
        cancelRide,
        getRideHistory,
        getAnalytics,
        getAcademyStats,
        getCoaches,
        setUserRole,
        getAcademySettings,
        updateAcademySettings,
        subscribeToPractices,
        unsubscribeFromPractices,
        subscribeToAttendance,
        unsubscribeFromAttendance,
        claimAdmin,
        getMyTrustScore,
        getTrustScore,
        calculateTrustScore,
        updateTrustScoreManual,
        uploadVerificationDoc,
        getMyVerificationDocs,
        getPendingVerifications,
        reviewVerificationDoc,
        getAllTrustScores,
        isUserVisible,
        escapeHtml
    };
})();

window.Vogyr = Vogyr;
