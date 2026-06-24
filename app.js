// app.js - CoDrive Core Platform Logic
// Handles authentication, ride matching, data persistence using Supabase

const CoDrive = (function () {

    // === AUTHENTICATION ===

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
        const { data } = await supabaseClient
            .from('users')
            .select('*')
            .eq('id', user.id)
            .single();
        return data || null;
    }

    async function register(fullName, email, password, role) {
        let data, error;
        for (let attempt = 0; attempt < 3; attempt++) {
            ({ data, error } = await supabaseClient.auth.signUp({ email, password }));
            if (!error) break;
            const msg = (error.message || '').toLowerCase();
            const isRateLimit = msg.includes('rate limit') || msg.includes('rate_limit') || error.status === 429;
            if (!isRateLimit || attempt === 2) {
                return { success: false, message: error.message };
            }
            await new Promise(r => setTimeout(r, 2000 * (attempt + 1)));
        }
        if (error) return { success: false, message: error.message };

        const { error: insertError } = await supabaseClient.from('users').insert({
            id: data.user.id,
            fullName: fullName,
            email: email,
            role: role || 'parent',
            avatar: '',
            phone: '',
            address: '',
            club: '',
            team: '',
            vehicle: null,
            preferences: { maxDistance: 10, timeFlexibility: 15 }
        });

        if (insertError) return { success: false, message: insertError.message };
        return { success: true, user: data.user };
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

    // === RIDE SERVICE ===

    async function offerRide(rideData) {
        const currentUser = await getCurrentUser();
        if (!currentUser) return { success: false, message: 'Please log in to offer a ride.' };

        const vehicleInfo = rideData.vehicleInfo ||
            (currentUser.vehicle
                ? `${currentUser.vehicle.color} ${currentUser.vehicle.make} ${currentUser.vehicle.model}`
                : 'Private Car');

        const { data, error } = await supabaseClient.from('rides').insert({
            driver_id: currentUser.id,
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
        if (user) query = query.neq('driver_id', user.id);

        const { data, error } = await query;
        if (error) return [];
        return data || [];
    }

    // Used by find-ride.html and matches.html where raw data is needed
    async function getAllRides() {
        const { data } = await supabaseClient.from('rides').select('*');
        return data || [];
    }

    async function getAllRequests() {
        const { data } = await supabaseClient.from('requests').select('*');
        return data || [];
    }

    // === MATCH REQUESTS ===

    async function requestRide(rideId, pickupLocation, message) {
        const currentUser = await getCurrentUser();
        if (!currentUser) return { success: false, message: 'Please log in to request a ride.' };

        const { data: ride } = await supabaseClient
            .from('rides')
            .select('*')
            .eq('id', rideId)
            .single();

        if (!ride) return { success: false, message: 'Ride not found.' };

        // Check for duplicate pending request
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

        const { error: rideError } = await supabaseClient
            .from('rides')
            .update({ seats_available: req.rides.seats_available - 1 })
            .eq('id', req.ride_id);

        if (rideError) return { success: false, message: rideError.message };

        const { error } = await supabaseClient
            .from('requests')
            .update({ status: 'accepted' })
            .eq('id', requestId);

        if (error) return { success: false, message: error.message };
        return { success: true };
    }

    async function declineRequest(requestId) {
        const { error } = await supabaseClient
            .from('requests')
            .update({ status: 'declined' })
            .eq('id', requestId);

        if (error) return { success: false, message: error.message };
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

    // === NOTIFICATIONS ===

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
        await supabaseClient.from('notifications').insert({
            user_id: userId,
            type: type,
            message: message,
            reference_id: referenceId,
            read: false
        });
    }

    // === SMART MATCHING ===

    async function findSmartMatches() {
        const currentUser = await getCurrentUser();
        if (!currentUser) return [];

        if (currentUser.role === 'rider' || currentUser.role === 'parent') {
            const { data: rides } = await supabaseClient
                .from('rides')
                .select('*')
                .gt('seats_available', 0)
                .neq('driver_id', currentUser.id)
                .ilike('club', `%${currentUser.club || 'batting lanes'}%`)
                .limit(3);

            if (!rides) return [];

            const { data: myRequests } = await supabaseClient
                .from('requests')
                .select('ride_id')
                .eq('rider_id', currentUser.id);

            const requestedIds = new Set((myRequests || []).map(r => r.ride_id));
            return rides.filter(r => !requestedIds.has(r.id));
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

    // Export public API
    return {
        getCurrentUser,
        register,
        login,
        logout,
        updateProfile,
        offerRide,
        findRides,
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
        escapeHtml
    };
})();

window.CoDrive = CoDrive;
