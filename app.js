const Vogyr = (function () {

    const DEFAULT_AVATAR = 'data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxMDAgMTAwIj48cmVjdCB3aWR0aD0iMTAwIiBoZWlnaHQ9IjEwMCIgcng9IjUwIiBmaWxsPSIjZTRlNGU3Ii8+PGNpcmNsZSBjeD0iNTAiIGN5PSI0MCIgcj0iMTYiIGZpbGw9IiNhMWExYWEiLz48cGF0aCBkPSJNMjIgODJjMC0xNiAxMi41LTI4IDI4LTI4czI4IDEyIDI4IDI4IiBmaWxsPSIjYTExYWFhIi8+PC9zdmc+';

    function escapeHtml(str) {
        if (str === null || str === undefined) return '';
        return String(str)
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;')
            .replace(/'/g, '&#39;');
    }

    async function getCurrentUser() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return null;

        const { data: session } = await supabaseClient.auth.getSession();
        const isGoogleUser = user.app_metadata && user.app_metadata.provider === 'google';

        const { data, error } = await supabaseClient
            .from('users')
            .select('*')
            .eq('id', user.id)
            .single();

        if (error || !data) {
            if (!isGoogleUser) return null;
            const profile = await upsertGoogleUser(user);
            return profile;
        }

        return data;
    }

    async function upsertGoogleUser(user) {
        const fullName = user.user_metadata?.full_name || user.email?.split('@')[0] || 'User';
        const avatar = user.user_metadata?.avatar_url || user.user_metadata?.picture || '';

        const { data, error } = await supabaseClient
            .from('users')
            .upsert({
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
            .select()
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
        let data, error;
        for (let attempt = 0; attempt < 3; attempt++) {
            ({ data, error } = await supabaseClient.auth.signUp({
                email,
                password,
                options: {
                    data: {
                        full_name: fullName,
                        role: role || 'parent'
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

        const { error } = await supabaseClient
            .from('users')
            .update(profileData)
            .eq('id', user.id);

        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function offerRide(rideData) {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return { success: false, message: 'Please log in to offer a ride.' };

        const { data: currentUser } = await supabaseClient
            .from('users')
            .select('*')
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
            driver_phone: currentUser.phone || '',
            start_location: rideData.startLocation,
            destination: rideData.destination,
            date: rideData.date,
            time: rideData.time,
            seats: parseInt(rideData.seats),
            seats_available: parseInt(rideData.seats),
            club: rideData.club || currentUser.club || '',
            team: rideData.team || currentUser.team || '',
            vehicle_info: vehicleInfo
        }).select().single();

        if (error) return { success: false, message: error.message };
        return { success: true, ride: data };
    }

    async function findRides(searchParams) {
        const { data: { user } } = await supabaseClient.auth.getUser();

        let query = supabaseClient
            .from('rides')
            .select('*')
            .gt('seats_available', 0);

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
        return data || [];
    }

    async function getAllRides() {
        const { data } = await supabaseClient.from('rides').select('*');
        return data || [];
    }

    async function getAllRequests() {
        const { data } = await supabaseClient.from('requests').select('*');
        return data || [];
    }

    async function requestRide(rideId, pickupLocation, message) {
        const currentUser = await getCurrentUser();
        if (!currentUser) return { success: false, message: 'Please log in to request a ride.' };

        const { data: ride } = await supabaseClient
            .from('rides')
            .select('*')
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
            rider_phone: currentUser.phone || '',
            pickup_location: pickupLocation,
            message: message || '',
            status: 'pending'
        }).select().single();

        if (error) return { success: false, message: error.message };

        addNotification(ride.driver_id, 'request', `${currentUser.fullName} requested a ride to ${ride.destination}`, data.id);

        return { success: true, request: data };
    }

    async function acceptRequest(requestId) {
        const { data: req } = await supabaseClient
            .from('requests')
            .select('*, rides(*)')
            .eq('id', requestId)
            .single();

        if (!req) return { success: false, message: 'Request not found.' };
        if (!req.rides) return { success: false, message: 'Associated ride not found.' };
        if (req.rides.seats_available <= 0) return { success: false, message: 'No seats remaining.' };
        if (req.rides.driver_id !== (await getCurrentUser())?.id) {
            return { success: false, message: 'Only the driver can accept this request.' };
        }

        const { data: decremented, error: rideError } = await supabaseClient
            .from('rides')
            .update({ seats_available: req.rides.seats_available - 1 })
            .eq('id', req.ride_id)
            .eq('seats_available', req.rides.seats_available)
            .select()
            .single();

        if (rideError) return { success: false, message: rideError.message };
        if (!decremented) return { success: false, message: 'Seat was just taken by another request. Please refresh.' };

        const { error } = await supabaseClient
            .from('requests')
            .update({ status: 'accepted' })
            .eq('id', requestId)
            .eq('status', 'pending');

        if (error) {
            await supabaseClient
                .from('rides')
                .update({ seats_available: req.rides.seats_available })
                .eq('id', req.ride_id);
            return { success: false, message: error.message };
        }

        addNotification(req.rider_id, 'accepted', `Your ride request to ${req.rides.destination} was accepted by ${req.rides.driver_name}!`, requestId);

        return { success: true };
    }

    async function declineRequest(requestId) {
        const { data: req } = await supabaseClient
            .from('requests')
            .select('rider_id, driver_id, ride_id')
            .eq('id', requestId)
            .single();

        const { error } = await supabaseClient
            .from('requests')
            .update({ status: 'declined' })
            .eq('id', requestId);

        if (error) return { success: false, message: error.message };

        if (req) {
            const { data: ride } = await supabaseClient
                .from('rides')
                .select('destination, driver_name')
                .eq('id', req.ride_id)
                .single();
            if (ride) {
                addNotification(req.rider_id, 'declined', `Your ride request to ${ride.destination} was declined by ${ride.driver_name}.`, requestId);
            }
        }

        return { success: true };
    }

    async function getMyOffers() {
        const { data: { user } } = await supabaseClient.auth.getUser();
        if (!user) return [];
        const { data } = await supabaseClient
            .from('rides')
            .select('*')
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
            .select('*, rides(*)')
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
            .select('*, rides(*)')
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
            await supabaseClient.from('notifications').insert({
                user_id: userId,
                type: type,
                message: message,
                reference_id: referenceId,
                read: false
            });
        } catch (err) {
            console.warn('addNotification failed:', err);
        }
    }

    async function findSmartMatches() {
        const currentUser = await getCurrentUser();
        if (!currentUser) return [];

        if (currentUser.role === 'rider' || currentUser.role === 'parent') {
            let ridesQuery = supabaseClient
                .from('rides')
                .select('*')
                .gt('seats_available', 0)
                .neq('driver_id', currentUser.id);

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
            return rides.filter(r => !pendingIds.has(r.id));
        }

        if (currentUser.role === 'driver' || currentUser.role === 'coach') {
            const { data: requests } = await supabaseClient
                .from('requests')
                .select('*, rides(*)')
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
            .select('*')
            .gt('seats_available', 0);

        if (team && team !== 'Any') {
            query = query.ilike('team', `%${team}%`);
        }

        const { data, error } = await query;
        if (error) return [];
        return data || [];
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
        findRides,
        findSquadRides,
        getAllRides,
        getAllRequests,
        requestRide,
        acceptRequest,
        declineRequest,
        getMyOffers,
        getMyRequests,
        getIncomingRequests,
        getNotifications,
        markNotificationsRead,
        addNotification,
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
        escapeHtml
    };
})();

window.Vogyr = Vogyr;
