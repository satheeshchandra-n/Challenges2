public class DiabetesCareObservationTriggerHandler {

    public static void handleAfterInsert(List<CareObservation> newObservations) {
        processObservations(newObservations);
    }

    public static void handleAfterUpdate(List<CareObservation> newObservations) {
        processObservations(newObservations);
    }

    private static void processObservations(List<CareObservation> newObservations) {

        // 1️⃣ Get ADA thresholds from Custom Metadata
        Diabetes_Threshold__mdt thresholds = [
            SELECT Target_Percentage__c, Warning_Percentage__c, Critical_Percentage__c
            FROM Diabetes_Threshold__mdt
            WHERE DeveloperName = 'Standard_Diabetes_Thresholds'
            LIMIT 1
        ];

        Set<Id> codeIds = new Set<Id>();
        Set<Id> observationIds = new Set<Id>();
        Map<Id, Decimal> observationHbA1cMap = new Map<Id, Decimal>();

        // 2️⃣ Collect CodeIds
        for (CareObservation obs : newObservations) {
            if (obs.CodeId != null) {
                codeIds.add(obs.CodeId);
            }
        }

        // 3️⃣ Query CodeSet once
        Map<Id, CodeSet> codeMap = new Map<Id, CodeSet>(
            [SELECT Id, Name FROM CodeSet WHERE Id IN :codeIds]
        );

        // 4️⃣ Identify qualifying HbA1c observations
        for (CareObservation obs : newObservations) {

            CodeSet code = codeMap.get(obs.CodeId);
            String codeName = code != null ? code.Name : null;

            if (
                codeName == 'HbA1c' &&
                obs.ObservationStatus == 'final' &&
                obs.ObservedValueType == 'Quantity' &&
                obs.ObservedValueNumerator != null &&
                obs.ObservedValueNumerator >= thresholds.Warning_Percentage__c &&
                obs.ObservedSubjectId != null
            ) {
                observationIds.add(obs.Id);
                observationHbA1cMap.put(obs.Id, obs.ObservedValueNumerator);
            }
        }

        if (observationIds.isEmpty()) {
            return;
        }

        // 5️⃣ Query existing Tasks ONCE
        Map<Id, Task> existingTaskMap = new Map<Id, Task>();
        for (Task t : [
            SELECT Id, WhatId
            FROM Task
            WHERE WhatId IN :observationIds
            AND Subject LIKE '%HbA1c Follow-up%'
            AND Status != 'Completed'
            AND CreatedDate = LAST_N_DAYS:30
        ]) {
            existingTaskMap.put(t.WhatId, t);
        }

        // 6️⃣ Create Tasks in bulk
        List<Task> tasksToCreate = new List<Task>();

        for (Id obsId : observationIds) {

            if (existingTaskMap.containsKey(obsId)) {
                continue;
            }

            Decimal hba1cValue = observationHbA1cMap.get(obsId);

            Task followUpTask = new Task();
            followUpTask.Subject = 'HbA1c Follow-up Required';
            followUpTask.WhatId = obsId;
            followUpTask.ActivityDate = Date.today().addDays(3);
            followUpTask.Status = 'Not Started';
            followUpTask.Type = 'Call';

            // Priority based on ADA thresholds
            if (hba1cValue >= thresholds.Critical_Percentage__c) {
                followUpTask.Priority = 'High';
            } else {
                followUpTask.Priority = 'Normal';
            }

            followUpTask.Description =
                'Patient HbA1c level: ' + String.valueOf(hba1cValue) + '%.\n\n' +
                'ADA Thresholds:\n' +
                'Target < ' + thresholds.Target_Percentage__c + '%\n' +
                'Warning ≥ ' + thresholds.Warning_Percentage__c + '%\n' +
                'Critical ≥ ' + thresholds.Critical_Percentage__c + '%\n\n' +
                'Please schedule follow-up care.';

            tasksToCreate.add(followUpTask);
        }

        // 7️⃣ Single DML
        if (!tasksToCreate.isEmpty()) {
            insert tasksToCreate;
        }
    }
}
